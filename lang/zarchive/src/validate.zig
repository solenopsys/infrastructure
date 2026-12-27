const std = @import("std");
const rel = @import("rel_ptr.zig");
const arch = @import("archive.zig");
const str_mod = @import("string.zig");
const cont = @import("containers.zig");

pub const ValidateError = error{
    BufferTooSmall,
    MisalignedBuffer,
    MisalignedPointer,
    OutOfBounds,
    InvalidBool,
    InvalidEnumTag,
    InvalidOptionTag,
    InvalidUnionTag,
    InvalidUtf8,
    InvalidContainer,
    MaxDepthExceeded,
    InvalidHeader,
    SchemaMismatch,
};

pub const max_validation_depth: u32 = 64;

/// Validates that `bytes` contains a sound, properly aligned `Archived(T)` root
/// at the end of the buffer, recursively checking all relative pointers and tags.
pub fn validateRoot(comptime T: type, bytes: []const u8) ValidateError!usize {
    const ArchT = arch.Archived(T);
    const root_size = @sizeOf(ArchT);
    if (bytes.len < root_size) return error.BufferTooSmall;
    const root_pos = bytes.len - root_size;
    try validateAt(T, bytes, root_pos, 0);
    return root_pos;
}

/// Validates an `Archived(T)` value located at `pos` inside `bytes`.
pub fn validateAt(comptime T: type, bytes: []const u8, pos: usize, depth: u32) ValidateError!void {
    if (depth > max_validation_depth) return error.MaxDepthExceeded;

    const ArchT = arch.Archived(T);
    const size = @sizeOf(ArchT);
    const alignment = @alignOf(ArchT);

    // Bounds check without overflow
    if (pos > bytes.len or size > bytes.len - pos) return error.OutOfBounds;

    // Alignment check against actual memory address
    if (alignment > 1) {
        const addr = @intFromPtr(bytes.ptr) + pos;
        if (addr & (alignment - 1) != 0) {
            return if (depth == 0) error.MisalignedBuffer else error.MisalignedPointer;
        }
    }

    switch (@typeInfo(T)) {
        .void, .int, .float => {},
        .bool => {
            const b: *const rel.ArchivedBool = @ptrCast(@alignCast(bytes.ptr + pos));
            if (!b.isValid()) return error.InvalidBool;
        },
        .@"enum" => {
            const e: *const rel.ArchivedEnum(T) = @ptrCast(@alignCast(bytes.ptr + pos));
            if (!e.isValid()) return error.InvalidEnumTag;
        },
        .array => |a| {
            const ArchElem = arch.Archived(a.child);
            if (!needsDeepValidation(a.child)) return;
            for (0..a.len) |i| {
                try validateAt(a.child, bytes, pos + i * @sizeOf(ArchElem), depth + 1);
            }
        },
        .optional => |o| {
            const opt: *const ArchT = @ptrCast(@alignCast(bytes.ptr + pos));
            if (!opt.isValidTag()) return error.InvalidOptionTag;
            if (opt.isSome()) {
                try validateAt(o.child, bytes, pos + @offsetOf(ArchT, "value"), depth + 1);
            }
        },
        .pointer => |p| switch (p.size) {
            .one => {
                const box: *const ArchT = @ptrCast(@alignCast(bytes.ptr + pos));
                const ptr_pos = pos + @offsetOf(ArchT, "ptr");
                const target = try box.ptr.targetPos(ptr_pos);
                try validateAt(p.child, bytes, target, depth + 1);
            },
            .slice => {
                const s: *const ArchT = @ptrCast(@alignCast(bytes.ptr + pos));
                const len = s.lenNative();
                if (len == 0) return;

                const ptr_pos = pos + @offsetOf(ArchT, "ptr");
                const target = try s.ptr.targetPos(ptr_pos);

                const ArchElem = arch.Archived(p.child);
                const elem_size = @sizeOf(ArchElem);
                const elem_align = @alignOf(ArchElem);

                // Check total byte span without overflow
                const total_bytes = std.math.mul(usize, len, elem_size) catch return error.OutOfBounds;
                if (target > bytes.len or total_bytes > bytes.len - target) {
                    return error.OutOfBounds;
                }

                // Check target alignment
                if (elem_align > 1) {
                    const addr = @intFromPtr(bytes.ptr) + target;
                    if (addr & (elem_align - 1) != 0) return error.MisalignedPointer;
                }

                // Fast path: primitives like u8/u32/f64 need no per-element validation!
                if (!needsDeepValidation(p.child)) return;

                for (0..len) |i| {
                    try validateAt(p.child, bytes, target + i * elem_size, depth + 1);
                }
            },
            else => @compileError("Unsupported pointer kind in validateAt"),
        },
        .@"struct" => {
            switch (comptime arch.specialKind(T)) {
                .string => {
                    const s: *const str_mod.ArchivedString = @ptrCast(@alignCast(bytes.ptr + pos));
                    if (s.isInline()) {
                        const n = s.raw[7];
                        if (n > str_mod.ArchivedString.inline_capacity) return error.InvalidUtf8;
                        if (!std.unicode.utf8ValidateSlice(s.raw[0..n])) return error.InvalidUtf8;
                    } else {
                        const n = s.len();
                        if (n <= str_mod.ArchivedString.inline_capacity) return error.InvalidUtf8;
                        const rp: *const rel.RelPtr(u8) = @ptrCast(@alignCast(&s.raw[0]));
                        const target = try rp.targetPos(pos);
                        if (target > bytes.len or n > bytes.len - target) return error.OutOfBounds;
                        if (!std.unicode.utf8ValidateSlice(bytes[target .. target + n])) return error.InvalidUtf8;
                    }
                    return;
                },
                .hash_map => {
                    const m: *const ArchT = @ptrCast(@alignCast(bytes.ptr + pos));
                    const cap = m.capacity();
                    const len = m.count();
                    if (cap == 0) {
                        if (len != 0) return error.InvalidContainer;
                        return;
                    }
                    if ((cap & (cap - 1)) != 0 or len > cap) return error.InvalidContainer;

                    const ctrl_ptr_pos = pos + @offsetOf(ArchT, "ctrl");
                    const ctrl_target = try m.ctrl.targetPos(ctrl_ptr_pos);
                    if (ctrl_target > bytes.len or cap > bytes.len - ctrl_target) return error.OutOfBounds;

                    const SlotEntry = ArchT.SlotEntry;
                    const entries_ptr_pos = pos + @offsetOf(ArchT, "entries");
                    const entries_target = try m.entries.targetPos(entries_ptr_pos);
                    const total_entries_bytes = std.math.mul(usize, cap, @sizeOf(SlotEntry)) catch return error.OutOfBounds;
                    if (entries_target > bytes.len or total_entries_bytes > bytes.len - entries_target) return error.OutOfBounds;
                    if (@alignOf(SlotEntry) > 1) {
                        const addr = @intFromPtr(bytes.ptr) + entries_target;
                        if (addr & (@alignOf(SlotEntry) - 1) != 0) return error.MisalignedPointer;
                    }

                    const ctrls = bytes[ctrl_target .. ctrl_target + cap];
                    var occupied: usize = 0;
                    for (ctrls, 0..) |cb, i| {
                        if (cb == 0) continue;
                        if ((cb & 0x80) == 0) return error.InvalidContainer;
                        occupied += 1;
                        const entry_pos = entries_target + i * @sizeOf(SlotEntry);
                        if (needsDeepValidation(T.Key)) {
                            try validateAt(T.Key, bytes, entry_pos + @offsetOf(SlotEntry, "key"), depth + 1);
                        }
                        if (needsDeepValidation(T.Value)) {
                            try validateAt(T.Value, bytes, entry_pos + @offsetOf(SlotEntry, "value"), depth + 1);
                        }
                    }
                    if (occupied != len) return error.InvalidContainer;
                    return;
                },
                .ordered_map => {
                    const m: *const ArchT = @ptrCast(@alignCast(bytes.ptr + pos));
                    const len = m.count();
                    if (len == 0) return;

                    const SlotEntry = ArchT.SlotEntry;
                    const ptr_pos = pos + @offsetOf(ArchT, "entries") + @offsetOf(rel.ArchivedSlice(SlotEntry), "ptr");
                    const entries_target = try m.entries.ptr.targetPos(ptr_pos);
                    const total_bytes = std.math.mul(usize, len, @sizeOf(SlotEntry)) catch return error.OutOfBounds;
                    if (entries_target > bytes.len or total_bytes > bytes.len - entries_target) return error.OutOfBounds;
                    if (@alignOf(SlotEntry) > 1) {
                        const addr = @intFromPtr(bytes.ptr) + entries_target;
                        if (addr & (@alignOf(SlotEntry) - 1) != 0) return error.MisalignedPointer;
                    }

                    for (0..len) |i| {
                        const entry_pos = entries_target + i * @sizeOf(SlotEntry);
                        if (needsDeepValidation(T.Key)) {
                            try validateAt(T.Key, bytes, entry_pos + @offsetOf(SlotEntry, "key"), depth + 1);
                        }
                        if (needsDeepValidation(T.Value)) {
                            try validateAt(T.Value, bytes, entry_pos + @offsetOf(SlotEntry, "value"), depth + 1);
                        }
                    }
                    return;
                },
                .none => {},
            }
            const fields = comptime arch.orderedStructFields(T);
            inline for (fields) |f| {
                if (needsDeepValidation(f.type)) {
                    try validateAt(f.type, bytes, pos + @offsetOf(ArchT, f.name), depth + 1);
                }
            }
        },
        .@"union" => |u| {
            const un: *const ArchT = @ptrCast(@alignCast(bytes.ptr + pos));
            if (!un.isValidTag()) return error.InvalidUnionTag;
            const Tag = u.tag_type orelse @compileError("Untagged union not supported");
            const active = un.activeTag();
            const payload_pos = pos + @offsetOf(ArchT, "payload");
            inline for (u.field_names, u.field_types) |fname, ft| {
                if (active == @field(Tag, fname)) {
                    if (ft != void and needsDeepValidation(ft)) {
                        try validateAt(ft, bytes, payload_pos, depth + 1);
                    }
                    return;
                }
            }
            return error.InvalidUnionTag;
        },
        else => @compileError("Unsupported type in validateAt: " ++ @typeName(T)),
    }
}

/// Comptime check: returns false for plain-old-data primitives (int/float/void)
/// and structs/arrays composed exclusively of them, allowing O(1) slice validation.
pub fn needsDeepValidation(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .void, .int, .float => false,
        .bool, .@"enum", .optional, .pointer, .@"union" => true,
        .array => |a| needsDeepValidation(a.child),
        .@"struct" => comptime blk: {
            if (arch.specialKind(T) != .none) break :blk true;
            for (arch.orderedStructFields(T)) |f| {
                if (needsDeepValidation(f.type)) break :blk true;
            }
            break :blk false;
        },
        else => true,
    };
}
