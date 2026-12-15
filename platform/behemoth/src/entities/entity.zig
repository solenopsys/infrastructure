const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const column = @import("column.zig");
const format = @import("../storage/format.zig");
const schema = @import("schema.zig");
const tree = @import("../storage/tree.zig");
const Allocator = std.mem.Allocator;

const Error = @import("../errors.zig").Error;
const Hash = blocks.Hash;
const Store = blocks.Store;
const Value = schema.Value;
const Field = schema.Field;
const KeyRange = tree.Range;
const KvVisitor = tree.Visitor;

pub const RowRange = struct { start: ?u64 = null, end: ?u64 = null };
pub const RowVisitor = *const fn (?*anyopaque, u64, []const Value) Error!bool;
pub const Representation = enum(u8) { table = 1, column = 2, kv = 3 };

pub const Row = struct {
    values: []const Value,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Row) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const Definition = struct {
    fields: []const Field,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Definition) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

const Snapshot = struct {
    kind: Representation,
    definition: ?Hash,
    root: ?Hash,

    fn load(store: *Store, hash: Hash) Error!Snapshot {
        var reader: format.Reader = .{ .remaining = try store.payload(.snapshot, hash) };
        const kind = try format.tag(Representation, try reader.int(u8));
        const definition = if (kind == .kv) null else (try reader.take(32))[0..32].*;
        const root: ?Hash = switch (try reader.int(u8)) {
            0 => null,
            1 => (try reader.take(32))[0..32].*,
            else => return error.BadFormat,
        };
        try reader.done();
        return .{ .kind = kind, .definition = definition, .root = root };
    }

    fn save(self: Snapshot, store: *Store) Error!Hash {
        var bytes: [66]u8 = undefined;
        var cursor: usize = 1;
        bytes[0] = @backingInt(self.kind);
        if (self.definition) |hash| {
            @memcpy(bytes[cursor..][0..32], &hash);
            cursor += 32;
        }
        bytes[cursor] = @intFromBool(self.root != null);
        cursor += 1;
        if (self.root) |hash| {
            @memcpy(bytes[cursor..][0..32], &hash);
            cursor += 32;
        }
        return store.put(.snapshot, bytes[0..cursor]);
    }
};

pub const Entity = struct {
    store: *Store,
    snapshot: Hash,

    pub fn create(store: *Store, kind: Representation, fields: []const Field) Error!Entity {
        var arena = std.heap.ArenaAllocator.init(store.allocator);
        defer arena.deinit();
        if (kind == .kv and fields.len != 0) return error.WrongRepresentation;
        const definition_hash = if (kind == .kv) null else try schema.save(store, arena.allocator(), fields, null);
        const state: Snapshot = .{ .kind = kind, .definition = definition_hash, .root = null };
        return .{ .store = store, .snapshot = try state.save(store) };
    }

    pub fn open(store: *Store, snapshot: Hash) Error!Entity {
        _ = try Snapshot.load(store, snapshot);
        return .{ .store = store, .snapshot = snapshot };
    }

    pub fn representation(self: Entity) Error!Representation {
        return (try Snapshot.load(self.store, self.snapshot)).kind;
    }

    // The returned field names and defaults are valid while both the
    // definition and store are alive.
    pub fn definition(self: Entity, allocator: Allocator) Error!Definition {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const state = try Snapshot.load(self.store, self.snapshot);
        const hash = state.definition orelse return error.WrongRepresentation;
        const layout = try schema.load(self.store, arena.allocator(), hash);
        return .{ .fields = layout.fields, .arena = arena };
    }

    pub fn alterSchema(self: *Entity, fields: []const Field) Error!void {
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try Snapshot.load(self.store, self.snapshot);
        const old_hash = state.definition orelse return error.WrongRepresentation;
        state.definition = try schema.alter(self.store, temp, old_hash, fields, state.root != null);
        self.snapshot = try state.save(self.store);
    }

    pub fn putKV(self: *Entity, key: []const u8, value: []const u8) Error!void {
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try self.kvState();
        const encoded = try self.store.putRef(temp, value, 1024);
        state.root = try tree.set(self.store, temp, state.root, key, encoded);
        self.snapshot = try state.save(self.store);
    }

    // An existing value is an allocator-owned slice, including empty values.
    pub fn getKV(self: Entity, allocator: Allocator, key: []const u8) Error!?[]u8 {
        const state = try self.kvState();
        const encoded = (try tree.get(self.store, state.root, key)) orelse return null;
        const bytes = try self.store.readRef(allocator, encoded);
        if (encoded[0] == 1) return @constCast(bytes);
        return try allocator.dupe(u8, bytes);
    }

    pub fn deleteKV(self: *Entity, key: []const u8) Error!bool {
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        var state = try self.kvState();
        const next = try tree.set(self.store, arena.allocator(), state.root, key, null);
        if (equalOptionalHash(next, state.root)) return false;
        state.root = next;
        self.snapshot = try state.save(self.store);
        return true;
    }

    pub fn scanKV(self: Entity, range: KeyRange, context: ?*anyopaque, visitor: KvVisitor) Error!bool {
        const state = try self.kvState();
        var scan: KvScan = .{ .store = self.store, .context = context, .visitor = visitor };
        return tree.scan(self.store, state.root, range, &scan, KvScan.visit);
    }

    fn kvState(self: Entity) Error!Snapshot {
        const state = try Snapshot.load(self.store, self.snapshot);
        if (state.kind != .kv) return error.WrongRepresentation;
        return state;
    }

    // Values follow the order of the current schema.
    pub fn putRow(self: *Entity, id: u64, values: []const Value) Error!void {
        _ = try self.changeRow(id, values);
    }

    pub fn deleteRow(self: *Entity, id: u64) Error!bool {
        return self.changeRow(id, null);
    }

    fn changeRow(self: *Entity, id: u64, values: ?[]const Value) Error!bool {
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try Snapshot.load(self.store, self.snapshot);
        const current_hash = state.definition orelse return error.WrongRepresentation;
        const current = try schema.load(self.store, temp, current_hash);
        if (values) |row| try schema.validate(current, row);

        const key = intKey(if (state.kind == .column) id / column.group_size else id);
        var encoded: ?[]const u8 = null;
        if (state.kind == .table) {
            if (values) |row| {
                encoded = try schema.storeRow(self.store, temp, current_hash, current, row);
            }
        } else {
            const slot: column.Slot = @intCast(id % column.group_size);
            const old = if (try tree.get(self.store, state.root, &key)) |entry|
                try column.Group.load(self.store, temp, try parseHash(entry))
            else
                null;
            if (values == null and (old == null or old.?.mask & column.bit(slot) == 0)) return false;
            if (try column.change(self.store, temp, current, current_hash, old, slot, values)) |hash| {
                encoded = try temp.dupe(u8, &hash);
            }
        }

        const next = try tree.set(self.store, temp, state.root, &key, encoded);
        if (equalOptionalHash(next, state.root)) return false;
        state.root = next;
        self.snapshot = try state.save(self.store);
        return true;
    }

    // Pass null for all fields, or a slice of stable field IDs in the desired
    // order. The result must be released before its backing store.
    pub fn getRow(self: Entity, allocator: Allocator, id: u64, projection: ?[]const u32) Error!?Row {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const temp = arena.allocator();
        const state = try Snapshot.load(self.store, self.snapshot);
        const hash = state.definition orelse return error.WrongRepresentation;
        const current = try schema.load(self.store, temp, hash);
        const selected = try schema.selectFields(temp, current, projection);
        const key = intKey(if (state.kind == .column) id / column.group_size else id);
        const entry = (try tree.get(self.store, state.root, &key)) orelse {
            arena.deinit();
            return null;
        };
        const values = try temp.alloc(Value, selected.len);
        if (state.kind == .table) {
            try schema.readTable(self.store, temp, hash, current, selected, entry, values);
        } else {
            const group = try column.Group.load(self.store, temp, try parseHash(entry));
            const slot: column.Slot = @intCast(id % column.group_size);
            if (group.mask & column.bit(slot) == 0) {
                arena.deinit();
                return null;
            }
            const columns = try readColumns(self.store, temp, hash, current, selected, group);
            try fillColumns(columns, group.mask, slot, values);
        }
        return .{ .arena = arena, .values = values };
    }

    // Range endpoints are inclusive/exclusive. Visitors can stop the scan by
    // returning false; their slices are valid only for the duration of the call.
    pub fn scanRows(
        self: Entity,
        range: RowRange,
        projection: ?[]const u32,
        context: ?*anyopaque,
        visitor: RowVisitor,
    ) Error!bool {
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const state = try Snapshot.load(self.store, self.snapshot);
        const hash = state.definition orelse return error.WrongRepresentation;
        const current = try schema.load(self.store, temp, hash);
        const selected = try schema.selectFields(temp, current, projection);
        if (range.end) |end| {
            if ((range.start orelse 0) >= end) return true;
        }
        const group_size: u64 = if (state.kind == .column) column.group_size else 1;
        const first = if (range.start) |start| intKey(start / group_size) else null;
        const last = if (range.end) |end|
            intKey(if (state.kind == .column) (end - 1) / group_size + 1 else end)
        else
            null;
        var scan: RowScan = .{
            .store = self.store,
            .kind = state.kind,
            .hash = hash,
            .current = current,
            .selected = selected,
            .range = range,
            .context = context,
            .visitor = visitor,
        };
        return tree.scan(self.store, state.root, .{
            .start = if (first) |*key| key else null,
            .end = if (last) |*key| key else null,
        }, &scan, RowScan.visit);
    }
};

const KvScan = struct {
    store: *Store,
    context: ?*anyopaque,
    visitor: KvVisitor,

    fn visit(ctx: ?*anyopaque, key: []const u8, encoded: []const u8) Error!bool {
        const self: *KvScan = @ptrCast(@alignCast(ctx.?));
        const value = try self.store.readRef(self.store.allocator, encoded);
        defer if (encoded[0] == 1) self.store.allocator.free(value);
        return self.visitor(self.context, key, value);
    }
};

const RowScan = struct {
    store: *Store,
    kind: Representation,
    hash: Hash,
    current: schema.Layout,
    selected: []const usize,
    range: RowRange,
    context: ?*anyopaque,
    visitor: RowVisitor,

    fn visit(ctx: ?*anyopaque, key: []const u8, encoded: []const u8) Error!bool {
        const self: *RowScan = @ptrCast(@alignCast(ctx.?));
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        if (key.len != 8) return error.BadFormat;
        const id = std.mem.readInt(u64, key[0..8], .big);
        const values = try temp.alloc(Value, self.selected.len);
        if (self.kind == .table) {
            try schema.readTable(self.store, temp, self.hash, self.current, self.selected, encoded, values);
            return self.visitor(self.context, id, values);
        }

        const group = try column.Group.load(self.store, temp, try parseHash(encoded));
        const columns = try readColumns(self.store, temp, self.hash, self.current, self.selected, group);
        if (id > std.math.maxInt(u64) / column.group_size) return error.BadFormat;
        const first = id * column.group_size;
        var remaining = group.mask;
        while (remaining != 0) : (remaining &= remaining - 1) {
            const slot: column.Slot = @intCast(@ctz(remaining));
            const row_id = first + @as(u64, slot);
            if (row_id < (self.range.start orelse 0)) continue;
            if (self.range.end) |end| {
                if (row_id >= end) break;
            }
            try fillColumns(columns, group.mask, slot, values);
            if (!try self.visitor(self.context, row_id, values)) return false;
        }
        return true;
    }
};

fn readColumns(
    store: *Store,
    temp: Allocator,
    hash: Hash,
    current: schema.Layout,
    selected: []const usize,
    group: column.Group,
) Error![]column.Projected {
    const layout = if (std.mem.eql(u8, &hash, &group.schema_hash)) current else try schema.load(store, temp, group.schema_hash);
    const columns = try temp.alloc(column.Projected, selected.len);
    for (columns, selected) |*result, index| {
        result.* = try column.project(store, temp, group, layout, current.fields[index]);
    }
    return columns;
}

fn fillColumns(columns: []const column.Projected, mask: u64, slot: column.Slot, values: []Value) Error!void {
    const index = column.rank(mask, slot);
    for (columns, values) |source, *value| value.* = try source.get(index);
}

fn equalOptionalHash(first: ?Hash, second: ?Hash) bool {
    if (first) |a| return if (second) |b| std.mem.eql(u8, &a, &b) else false;
    return second == null;
}

fn parseHash(bytes: []const u8) Error!Hash {
    if (bytes.len != 32) return error.BadFormat;
    return bytes[0..32].*;
}

fn intKey(id: u64) [8]u8 {
    var key: [8]u8 = undefined;
    std.mem.writeInt(u64, &key, id, .big);
    return key;
}

test "snapshot kind and optional root round trip without treating a zero hash as absence" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const snapshot = Snapshot{ .kind = .kv, .definition = null, .root = @splat(0) };
    const restored = try Snapshot.load(&store, try snapshot.save(&store));
    try std.testing.expectEqual(snapshot, restored);
}
