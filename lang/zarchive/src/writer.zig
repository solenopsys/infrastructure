const std = @import("std");
const builtin = @import("builtin");
const rel = @import("rel_ptr.zig");
const arch = @import("archive.zig");
const str_mod = @import("string.zig");
const cont = @import("containers.zig");

pub const SerializeError = std.mem.Allocator.Error || error{
    OffsetOverflow,
    SliceTooLong,
    StringTooLong,
    InvalidUtf8,
};

/// Returns true if `T` has identical bit representation in native memory and in
/// `Archived(T)` on the current host (e.g., `u8..u128`, `i8..i128`, `f32`, `f64` on little-endian).
fn isDirectCopySliceElem(comptime T: type) bool {
    if (builtin.cpu.arch.endian() != .little) return false;
    return switch (@typeInfo(T)) {
        .int => |i| i.bits == 8 or i.bits == 16 or i.bits == 32 or i.bits == 64 or i.bits == 128,
        .float => |f| f.bits == 32 or f.bits == 64,
        else => false,
    };
}

/// Returns true if `Archived(T)` contains internal alignment padding bytes that must be zeroed.
fn hasInternalPadding(comptime T: type) bool {
    return comptime switch (@typeInfo(T)) {
        .@"struct" => blk: {
            if (arch.specialKind(T) != .none) break :blk false;
            const ArchT = arch.Archived(T);
            const fields = arch.orderedStructFields(T);
            var sum: usize = 0;
            for (fields) |f| {
                sum += @sizeOf(arch.Archived(f.type));
            }
            break :blk sum != @sizeOf(ArchT);
        },
        .optional, .@"union" => true,
        else => false,
    };
}

/// Owned byte buffer guaranteed to be 16-byte aligned so archived structs
/// can be zero-copy cast without unaligned pointer UB.
pub const AlignedBuffer = struct {
    allocator: std.mem.Allocator,
    data: []align(16) u8,
    len: usize,

    pub fn init(allocator: std.mem.Allocator) AlignedBuffer {
        return .{
            .allocator = allocator,
            .data = &.{},
            .len = 0,
        };
    }

    pub fn initCapacity(allocator: std.mem.Allocator, cap: usize) std.mem.Allocator.Error!AlignedBuffer {
        if (cap == 0) return init(allocator);
        const mem = try allocator.alignedAlloc(u8, .@"16", cap);
        return .{
            .allocator = allocator,
            .data = mem,
            .len = 0,
        };
    }

    pub fn deinit(self: *AlignedBuffer) void {
        if (self.data.len > 0) {
            self.allocator.free(self.data);
        }
        self.* = undefined;
    }

    pub fn reset(self: *AlignedBuffer) void {
        self.len = 0;
    }

    pub fn bytes(self: *const AlignedBuffer) []align(16) const u8 {
        return self.data[0..self.len];
    }

    pub fn bytesMut(self: *AlignedBuffer) []align(16) u8 {
        return self.data[0..self.len];
    }

    pub inline fn ensureUnusedCapacity(self: *AlignedBuffer, additional: usize) std.mem.Allocator.Error!void {
        const required = self.len + additional;
        if (required <= self.data.len) return;
        return self.growSlow(required);
    }

    noinline fn growSlow(self: *AlignedBuffer, required: usize) std.mem.Allocator.Error!void {
        var new_cap: usize = if (self.data.len == 0) 4096 else self.data.len * 2;
        while (new_cap < required) {
            new_cap *= 2;
        }
        const new_mem = try self.allocator.alignedAlloc(u8, .@"16", new_cap);
        if (self.len > 0) {
            @memcpy(new_mem[0..self.len], self.data[0..self.len]);
        }
        if (self.data.len > 0) {
            self.allocator.free(self.data);
        }
        self.data = new_mem;
    }

    pub inline fn pos(self: *const AlignedBuffer) usize {
        return self.len;
    }

    /// Pads with zeroes up to `alignment` (must be power of two and <= 16).
    pub inline fn alignTo(self: *AlignedBuffer, comptime alignment: usize) std.mem.Allocator.Error!usize {
        if (alignment <= 1) return self.len;
        const mask = alignment - 1;
        const rem = self.len & mask;
        if (rem != 0) {
            const pad = alignment - rem;
            try self.ensureUnusedCapacity(pad);
            @memset(self.data[self.len .. self.len + pad], 0);
            self.len += pad;
        }
        return self.len;
    }

    /// Reserves `size` aligned bytes without zero-filling (caller must initialize them).
    /// Alignment padding before `start` is still zeroed.
    pub inline fn reserveUninit(self: *AlignedBuffer, size: usize, comptime alignment: usize) std.mem.Allocator.Error!usize {
        const mask = if (alignment > 1) alignment - 1 else 0;
        const pad = if (alignment > 1) ((alignment - (self.len & mask)) & mask) else 0;
        try self.ensureUnusedCapacity(pad + size);
        if (pad != 0) {
            @memset(self.data[self.len .. self.len + pad], 0);
            self.len += pad;
        }
        const start = self.len;
        self.len += size;
        return start;
    }

    /// Reserves `size` zero-initialized bytes aligned to `alignment`, returning their start offset.
    pub inline fn reserve(self: *AlignedBuffer, size: usize, comptime alignment: usize) std.mem.Allocator.Error!usize {
        const start = try self.reserveUninit(size, alignment);
        if (size > 0) {
            @memset(self.data[start .. start + size], 0);
        }
        return start;
    }

    pub inline fn writeBytes(self: *AlignedBuffer, src: []const u8) std.mem.Allocator.Error!usize {
        const start = self.len;
        if (src.len > 0) {
            try self.ensureUnusedCapacity(src.len);
            @memcpy(self.data[start .. start + src.len], src);
            self.len = start + src.len;
        }
        return start;
    }

    pub inline fn writeBytesAligned(self: *AlignedBuffer, src: []const u8, comptime alignment: usize) std.mem.Allocator.Error!usize {
        const start = try self.reserveUninit(src.len, alignment);
        if (src.len > 0) {
            @memcpy(self.data[start .. start + src.len], src);
        }
        return start;
    }
};

/// Two-phase bottom-up serializer (rkyv-style):
/// Phase 1 writes all out-of-line children (slices, boxes) and collects their buffer offsets.
/// Phase 2 writes the parent object at the end of the buffer with relative pointers to children.
pub const Serializer = struct {
    buf: AlignedBuffer,

    pub fn init(allocator: std.mem.Allocator) Serializer {
        return .{ .buf = AlignedBuffer.init(allocator) };
    }

    pub fn initCapacity(allocator: std.mem.Allocator, cap: usize) std.mem.Allocator.Error!Serializer {
        return .{ .buf = try AlignedBuffer.initCapacity(allocator, cap) };
    }

    pub fn deinit(self: *Serializer) void {
        self.buf.deinit();
    }

    /// Transfers ownership of the finished aligned buffer to the caller.
    pub fn toOwnedBuffer(self: *Serializer) AlignedBuffer {
        const out = self.buf;
        self.buf = AlignedBuffer.init(out.allocator);
        return out;
    }

    /// Serializes `value` as the root object at the end of the buffer.
    pub fn serializeRoot(self: *Serializer, comptime T: type, value: T) SerializeError!usize {
        const resolver = try self.serializeChildren(T, value);
        const ArchT = arch.Archived(T);
        const root_pos = if (comptime hasInternalPadding(T))
            try self.buf.reserve(@sizeOf(ArchT), @alignOf(ArchT))
        else
            try self.buf.reserveUninit(@sizeOf(ArchT), @alignOf(ArchT));
        try resolveAt(T, self.buf.data.ptr, value, resolver, root_pos);
        return root_pos;
    }

    /// Phase 1: write all out-of-line children and return a `Resolver(T)` with their offsets.
    pub fn serializeChildren(self: *Serializer, comptime T: type, value: T) SerializeError!arch.Resolver(T) {
        return switch (@typeInfo(T)) {
            .void, .bool, .int, .float, .@"enum" => {},
            .optional => |o| {
                const R = arch.Resolver(o.child);
                if (R == void) return {};
                if (value) |v| {
                    return try self.serializeChildren(o.child, v);
                }
                return null;
            },
            .array => |a| {
                const R = arch.Resolver(a.child);
                if (R == void) return {};
                var resolvers: [a.len]R = undefined;
                for (value, 0..) |elem, i| {
                    resolvers[i] = try self.serializeChildren(a.child, elem);
                }
                return resolvers;
            },
            .pointer => |p| switch (p.size) {
                .one => {
                    const child_resolver = try self.serializeChildren(p.child, value.*);
                    const ArchChild = arch.Archived(p.child);
                    const pos = if (comptime hasInternalPadding(p.child))
                        try self.buf.reserve(@sizeOf(ArchChild), @alignOf(ArchChild))
                    else
                        try self.buf.reserveUninit(@sizeOf(ArchChild), @alignOf(ArchChild));
                    try resolveAt(p.child, self.buf.data.ptr, value.*, child_resolver, pos);
                    return pos;
                },
                .slice => {
                    if (value.len > std.math.maxInt(u32)) return error.SliceTooLong;
                    if (value.len == 0) return 0;

                    const Elem = p.child;
                    const ArchElem = arch.Archived(Elem);
                    const ElemResolver = arch.Resolver(Elem);

                    // Fast path: direct memcpy for little-endian primitive slices (`[]const u8`, `[]const u32`, etc.)
                    if (comptime isDirectCopySliceElem(Elem)) {
                        const raw_bytes = std.mem.sliceAsBytes(value);
                        return try self.buf.writeBytesAligned(raw_bytes, @alignOf(ArchElem));
                    }

                    // If elements have out-of-line children, serialize all children first
                    // so the element array itself remains contiguous in the buffer.
                    if (ElemResolver != void) {
                        var stack_buf: [64]ElemResolver = undefined;
                        const resolvers = if (value.len <= stack_buf.len)
                            stack_buf[0..value.len]
                        else
                            try self.buf.allocator.alloc(ElemResolver, value.len);
                        defer if (value.len > stack_buf.len) self.buf.allocator.free(resolvers);

                        for (value, 0..) |elem, i| {
                            resolvers[i] = try self.serializeChildren(Elem, elem);
                        }

                        const total = @sizeOf(ArchElem) * value.len;
                        const array_pos = if (comptime hasInternalPadding(Elem))
                            try self.buf.reserve(total, @alignOf(ArchElem))
                        else
                            try self.buf.reserveUninit(total, @alignOf(ArchElem));
                        const base_ptr = self.buf.data.ptr;
                        for (value, 0..) |elem, i| {
                            try resolveAt(Elem, base_ptr, elem, resolvers[i], array_pos + i * @sizeOf(ArchElem));
                        }
                        return array_pos;
                    } else {
                        const total = @sizeOf(ArchElem) * value.len;
                        const array_pos = if (comptime hasInternalPadding(Elem))
                            try self.buf.reserve(total, @alignOf(ArchElem))
                        else
                            try self.buf.reserveUninit(total, @alignOf(ArchElem));
                        const base_ptr = self.buf.data.ptr;
                        for (value, 0..) |elem, i| {
                            try resolveAt(Elem, base_ptr, elem, {}, array_pos + i * @sizeOf(ArchElem));
                        }
                        return array_pos;
                    }
                },
                else => @compileError("Unsupported pointer kind in serializeChildren"),
            },
            .@"struct" => {
                switch (comptime arch.specialKind(T)) {
                    .string => {
                        const s = value.bytes;
                        if (!std.unicode.utf8ValidateSlice(s)) return error.InvalidUtf8;
                        if (s.len <= str_mod.ArchivedString.inline_capacity) return 0;
                        if (s.len > str_mod.ArchivedString.max_out_of_line_len) return error.StringTooLong;
                        return try self.buf.writeBytes(s);
                    },
                    .hash_map => return try self.serializeHashMapChildren(T, value),
                    .ordered_map => return try self.serializeOrderedMapChildren(T, value),
                    .none => {},
                }
                const R = arch.Resolver(T);
                if (R == void) return {};
                const fields = comptime arch.orderedStructFields(T);
                var res: R = undefined;
                inline for (fields) |f| {
                    @field(res, f.name) = try self.serializeChildren(f.type, @field(value, f.name));
                }
                return res;
            },
            .@"union" => |u| {
                const R = arch.Resolver(T);
                if (R == void) return {};
                const Tag = u.tag_type orelse @compileError("Untagged union not supported");
                const active: Tag = value;
                inline for (u.field_names, u.field_types) |fname, ft| {
                    if (active == @field(Tag, fname)) {
                        const child_res = try self.serializeChildren(ft, @field(value, fname));
                        return @unionInit(R, fname, child_res);
                    }
                }
                unreachable;
            },
            else => @compileError("Unsupported type in serializeChildren: " ++ @typeName(T)),
        };
    }

    fn serializeHashMapChildren(self: *Serializer, comptime MapT: type, value: MapT) SerializeError!arch.HashMapResolver {
        const K = MapT.Key;
        const V = MapT.Value;
        const items = value.entries;
        if (items.len == 0) {
            return .{ .ctrl_pos = 0, .entries_pos = 0, .cap = 0, .len = 0 };
        }
        if (items.len > std.math.maxInt(u32) / 2) return error.SliceTooLong;

        const cap = cont.hashMapCapacity(items.len);
        const mask = cap - 1;
        const alloc = self.buf.allocator;

        const ctrl_tmp = try alloc.alloc(u8, cap);
        defer alloc.free(ctrl_tmp);
        @memset(ctrl_tmp, 0);

        const slot_src_idx = try alloc.alloc(usize, cap);
        defer alloc.free(slot_src_idx);

        // Insert into open-addressing table (last duplicate key wins)
        var unique_count: u32 = 0;
        for (items, 0..) |kv, src_i| {
            const h = cont.hashKey(K, kv.key);
            const tag = cont.ctrlTag(h);
            var idx: usize = @as(usize, @truncate(h)) & mask;
            while (true) {
                if (ctrl_tmp[idx] == 0) {
                    ctrl_tmp[idx] = tag;
                    slot_src_idx[idx] = src_i;
                    unique_count += 1;
                    break;
                }
                if (ctrl_tmp[idx] == tag and nativeKeyEql(K, items[slot_src_idx[idx]].key, kv.key)) {
                    slot_src_idx[idx] = src_i;
                    break;
                }
                idx = (idx + 1) & mask;
            }
        }

        // Phase 1: serialize children of every occupied slot
        const KR = arch.Resolver(K);
        const VR = arch.Resolver(V);
        const SlotRes = struct { k: KR, v: VR };
        const slot_resolvers = try alloc.alloc(SlotRes, cap);
        defer alloc.free(slot_resolvers);

        for (0..cap) |i| {
            if (ctrl_tmp[i] != 0) {
                const kv = items[slot_src_idx[i]];
                slot_resolvers[i] = .{
                    .k = try self.serializeChildren(K, kv.key),
                    .v = try self.serializeChildren(V, kv.value),
                };
            }
        }

        // Write control bytes array and zero-initialized entries array
        const ctrl_pos = try self.buf.writeBytes(ctrl_tmp);
        const ArchMap = arch.Archived(MapT);
        const SlotEntry = ArchMap.SlotEntry;
        const entries_pos = try self.buf.reserve(@sizeOf(SlotEntry) * cap, @alignOf(SlotEntry));
        const base_ptr = self.buf.data.ptr;

        for (0..cap) |i| {
            if (ctrl_tmp[i] != 0) {
                const kv = items[slot_src_idx[i]];
                const entry_pos = entries_pos + i * @sizeOf(SlotEntry);
                try resolveAt(K, base_ptr, kv.key, slot_resolvers[i].k, entry_pos + @offsetOf(SlotEntry, "key"));
                try resolveAt(V, base_ptr, kv.value, slot_resolvers[i].v, entry_pos + @offsetOf(SlotEntry, "value"));
            }
        }

        return .{
            .ctrl_pos = ctrl_pos,
            .entries_pos = entries_pos,
            .cap = @intCast(cap),
            .len = unique_count,
        };
    }

    fn serializeOrderedMapChildren(self: *Serializer, comptime MapT: type, value: MapT) SerializeError!arch.OrderedMapResolver {
        const K = MapT.Key;
        const V = MapT.Value;
        const items = value.entries;
        if (items.len == 0) {
            return .{ .entries_pos = 0, .len = 0 };
        }
        if (items.len > std.math.maxInt(u32)) return error.SliceTooLong;

        const alloc = self.buf.allocator;
        const order_idx = try alloc.alloc(usize, items.len);
        defer alloc.free(order_idx);
        for (0..items.len) |i| order_idx[i] = i;

        const SortCtx = struct {
            src: []const MapT.KV,
            pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                return cont.compareNativeKeys(K, ctx.src[a].key, ctx.src[b].key) == .lt;
            }
        };
        std.mem.sort(usize, order_idx, SortCtx{ .src = items }, SortCtx.lessThan);

        // Phase 1: serialize children in sorted order
        const KR = arch.Resolver(K);
        const VR = arch.Resolver(V);
        const EntryRes = struct { k: KR, v: VR };
        const resolvers = try alloc.alloc(EntryRes, items.len);
        defer alloc.free(resolvers);

        for (order_idx, 0..) |src_i, i| {
            const kv = items[src_i];
            resolvers[i] = .{
                .k = try self.serializeChildren(K, kv.key),
                .v = try self.serializeChildren(V, kv.value),
            };
        }

        const ArchMap = arch.Archived(MapT);
        const SlotEntry = ArchMap.SlotEntry;
        const entries_pos = try self.buf.reserve(@sizeOf(SlotEntry) * items.len, @alignOf(SlotEntry));
        const base_ptr = self.buf.data.ptr;

        for (order_idx, 0..) |src_i, i| {
            const kv = items[src_i];
            const entry_pos = entries_pos + i * @sizeOf(SlotEntry);
            try resolveAt(K, base_ptr, kv.key, resolvers[i].k, entry_pos + @offsetOf(SlotEntry, "key"));
            try resolveAt(V, base_ptr, kv.value, resolvers[i].v, entry_pos + @offsetOf(SlotEntry, "value"));
        }

        return .{
            .entries_pos = entries_pos,
            .len = @intCast(items.len),
        };
    }
};

fn nativeKeyEql(comptime K: type, a: K, b: K) bool {
    if (K == str_mod.String) return std.mem.eql(u8, a.bytes, b.bytes);
    return switch (@typeInfo(K)) {
        .int, .@"enum", .bool => a == b,
        .pointer => |p| if (p.size == .slice and p.child == u8) std.mem.eql(u8, a, b) else unreachable,
        .array => |arr| if (arr.child == u8) std.mem.eql(u8, &a, &b) else unreachable,
        else => unreachable,
    };
}

/// Phase 2: writes `Archived(T)` directly into `base_ptr + dest_pos` via typed pointers,
/// letting the optimizer merge/vectorize stores without per-field buffer indirection.
fn resolveAt(
    comptime T: type,
    base_ptr: [*]u8,
    value: T,
    resolver: arch.Resolver(T),
    dest_pos: usize,
) SerializeError!void {
    const ArchT = arch.Archived(T);
    switch (@typeInfo(T)) {
        .void => {},
        .bool => {
            const dst: *rel.ArchivedBool = @ptrCast(@alignCast(base_ptr + dest_pos));
            dst.* = rel.ArchivedBool.from(value);
        },
        .int => |i| {
            if (i.bits == 8) {
                const dst: *T = @ptrCast(@alignCast(base_ptr + dest_pos));
                dst.* = value;
            } else {
                const dst: *rel.Le(T) = @ptrCast(@alignCast(base_ptr + dest_pos));
                dst.* = rel.Le(T).from(value);
            }
        },
        .float => {
            const dst: *rel.Le(T) = @ptrCast(@alignCast(base_ptr + dest_pos));
            dst.* = rel.Le(T).from(value);
        },
        .@"enum" => {
            const dst: *rel.ArchivedEnum(T) = @ptrCast(@alignCast(base_ptr + dest_pos));
            dst.* = rel.ArchivedEnum(T).from(value);
        },
        .optional => |o| {
            const dst: *ArchT = @ptrCast(@alignCast(base_ptr + dest_pos));
            if (value) |v| {
                dst.tag = 1;
                const child_res = if (arch.Resolver(o.child) == void) {} else resolver.?;
                try resolveAt(o.child, base_ptr, v, child_res, dest_pos + @offsetOf(ArchT, "value"));
            } else {
                dst.tag = 0;
            }
        },
        .array => |a| {
            const ArchElem = arch.Archived(a.child);
            for (value, 0..) |elem, i| {
                const elem_res = if (arch.Resolver(a.child) == void) {} else resolver[i];
                try resolveAt(a.child, base_ptr, elem, elem_res, dest_pos + i * @sizeOf(ArchElem));
            }
        },
        .pointer => |p| switch (p.size) {
            .one => {
                const ptr_pos = dest_pos + @offsetOf(ArchT, "ptr");
                const off = try rel.RelPtr(arch.Archived(p.child)).computeOffset(ptr_pos, resolver);
                const dst: *ArchT = @ptrCast(@alignCast(base_ptr + dest_pos));
                dst.ptr = rel.RelPtr(arch.Archived(p.child)).fromOffset(off);
            },
            .slice => {
                const ptr_pos = dest_pos + @offsetOf(ArchT, "ptr");
                const off: i32 = if (value.len == 0)
                    0
                else
                    try rel.RelPtr(arch.Archived(p.child)).computeOffset(ptr_pos, resolver);
                const dst: *ArchT = @ptrCast(@alignCast(base_ptr + dest_pos));
                dst.* = .{
                    .ptr = rel.RelPtr(arch.Archived(p.child)).fromOffset(off),
                    .len = rel.Le(u32).from(@intCast(value.len)),
                };
            },
            else => unreachable,
        },
        .@"struct" => {
            switch (comptime arch.specialKind(T)) {
                .string => {
                    const dst: *str_mod.ArchivedString = @ptrCast(@alignCast(base_ptr + dest_pos));
                    const s = value.bytes;
                    if (s.len <= str_mod.ArchivedString.inline_capacity) {
                        str_mod.ArchivedString.writeInline(dst, s);
                    } else {
                        const off = try rel.RelPtr(u8).computeOffset(dest_pos, resolver);
                        str_mod.ArchivedString.writeOutOfLine(dst, off, s.len);
                    }
                    return;
                },
                .hash_map => {
                    const dst: *ArchT = @ptrCast(@alignCast(base_ptr + dest_pos));
                    const ctrl_ptr_pos = dest_pos + @offsetOf(ArchT, "ctrl");
                    const entries_ptr_pos = dest_pos + @offsetOf(ArchT, "entries");
                    const ctrl_off: i32 = if (resolver.cap == 0)
                        0
                    else
                        try rel.RelPtr(u8).computeOffset(ctrl_ptr_pos, resolver.ctrl_pos);
                    const entries_off: i32 = if (resolver.cap == 0)
                        0
                    else
                        try rel.RelPtr(ArchT.SlotEntry).computeOffset(entries_ptr_pos, resolver.entries_pos);
                    dst.* = .{
                        .ctrl = rel.RelPtr(u8).fromOffset(ctrl_off),
                        .entries = rel.RelPtr(ArchT.SlotEntry).fromOffset(entries_off),
                        .cap = rel.Le(u32).from(resolver.cap),
                        .len = rel.Le(u32).from(resolver.len),
                    };
                    return;
                },
                .ordered_map => {
                    const dst: *ArchT = @ptrCast(@alignCast(base_ptr + dest_pos));
                    const ptr_pos = dest_pos + @offsetOf(ArchT, "entries") + @offsetOf(rel.ArchivedSlice(ArchT.SlotEntry), "ptr");
                    const entries_off: i32 = if (resolver.len == 0)
                        0
                    else
                        try rel.RelPtr(ArchT.SlotEntry).computeOffset(ptr_pos, resolver.entries_pos);
                    dst.* = .{
                        .entries = .{
                            .ptr = rel.RelPtr(ArchT.SlotEntry).fromOffset(entries_off),
                            .len = rel.Le(u32).from(resolver.len),
                        },
                    };
                    return;
                },
                .none => {},
            }
            const fields = comptime arch.orderedStructFields(T);
            const ResT = arch.Resolver(T);
            inline for (fields) |f| {
                const field_pos = dest_pos + @offsetOf(ArchT, f.name);
                const field_res = if (ResT == void) {} else @field(resolver, f.name);
                try resolveAt(f.type, base_ptr, @field(value, f.name), field_res, field_pos);
            }
        },
        .@"union" => |u| {
            const Tag = u.tag_type orelse @compileError("Untagged union not supported");
            const WireInt = ArchT.WireTagInt;
            const active: Tag = value;
            const dst: *ArchT = @ptrCast(@alignCast(base_ptr + dest_pos));
            const tag_int: WireInt = @intCast(@intFromEnum(active));
            dst.tag = if (@sizeOf(WireInt) == 1) tag_int else rel.Le(WireInt).from(tag_int);

            const payload_pos = dest_pos + @offsetOf(ArchT, "payload");
            inline for (u.field_names, u.field_types) |fname, ft| {
                if (active == @field(Tag, fname)) {
                    if (ft != void) {
                        const field_res = if (arch.Resolver(T) == void) {} else @field(resolver, fname);
                        try resolveAt(ft, base_ptr, @field(value, fname), field_res, payload_pos);
                    }
                    return;
                }
            }
            unreachable;
        },
        else => @compileError("Unsupported type in resolveAt: " ++ @typeName(T)),
    }
}
