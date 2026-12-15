const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const schema = @import("schema.zig");
const Error = @import("../errors.zig").Error;
const Hash = blocks.Hash;
const Store = blocks.Store;
const Layout = schema.Layout;
const Value = schema.Value;
const Allocator = std.mem.Allocator;

pub const group_size = 64;
pub const Slot = u6;

pub fn bit(slot: Slot) u64 {
    return @as(u64, 1) << slot;
}

pub fn rank(mask: u64, slot: Slot) usize {
    return @popCount(mask & (bit(slot) - 1));
}

pub const Group = struct {
    schema_hash: Hash,
    mask: u64,
    refs: []const u8,

    pub fn load(store: *Store, allocator: Allocator, hash: Hash) Error!Group {
        var reader: format.Reader = .{ .remaining = try store.readObject(allocator, .column_group, hash) };
        const schema_hash = (try reader.take(32))[0..32].*;
        const mask = try reader.int(u64);
        if (mask == 0 or reader.remaining.len % @sizeOf(Hash) != 0) return error.BadFormat;
        return .{ .schema_hash = schema_hash, .mask = mask, .refs = reader.remaining };
    }

    fn read(self: Group, store: *Store, allocator: Allocator, index: usize, kind: schema.Type) Error!Column {
        if (index >= self.refs.len / @sizeOf(Hash)) return error.BadFormat;
        const hash = self.refs[index * @sizeOf(Hash) ..][0..@sizeOf(Hash)].*;
        const bytes = try store.readObject(allocator, .column, hash);
        return decodeColumn(kind, @popCount(self.mask), bytes);
    }
};

pub const Column = struct {
    kind: schema.Type,
    nulls: []const u8,
    data: []const u8,
    count: usize,

    pub fn get(self: Column, index: usize) Error!Value {
        if (index >= self.count) return error.BadFormat;
        if (schema.isNull(self.nulls, index)) return .null_value;
        if (schema.width(self.kind)) |width| {
            return schema.decode(self.kind, self.data[index * width ..][0..width]);
        }
        const start = try format.read(u32, self.data[index * 4 ..]);
        const end = try format.read(u32, self.data[(index + 1) * 4 ..]);
        if (start < (self.count + 1) * 4 or start > end or end > self.data.len) return error.BadFormat;
        return schema.decode(self.kind, self.data[start..end]);
    }
};

pub fn decodeColumn(kind: schema.Type, count: usize, bytes: []const u8) Error!Column {
    const header_size = (count + 7) / 8;
    if (bytes.len < header_size) return error.BadFormat;
    const data = bytes[header_size..];
    if (schema.width(kind)) |width| {
        if (data.len != width * count) return error.BadFormat;
    } else if (data.len < (count + 1) * @sizeOf(u32)) {
        return error.BadFormat;
    }
    return .{ .kind = kind, .nulls = bytes[0..header_size], .data = data, .count = count };
}

pub const Projected = union(enum) {
    stored: Column,
    missing: Value,

    pub fn get(self: Projected, index: usize) Error!Value {
        return switch (self) {
            .stored => |data| data.get(index),
            .missing => |value| value,
        };
    }
};

pub fn project(
    store: *Store,
    allocator: Allocator,
    group: Group,
    previous: Layout,
    field: schema.Field,
) Error!Projected {
    if (group.refs.len / @sizeOf(Hash) != previous.fields.len) return error.BadFormat;
    if (previous.find(field.id)) |index| {
        if (previous.fields[index].kind != field.kind) return error.BadFormat;
        return .{ .stored = try group.read(store, allocator, index, field.kind) };
    }
    return .{ .missing = try field.missing() };
}

pub fn saveColumn(store: *Store, allocator: Allocator, kind: schema.Type, values: []const Value) Error!Hash {
    var bytes: format.Bytes = .empty;
    defer bytes.deinit(allocator);
    const null_size = (values.len + 7) / 8;
    const width = schema.width(kind);
    const initial_size = if (width) |size| size * values.len else (values.len + 1) * 4;
    @memset(try bytes.addManyAsSlice(allocator, null_size + initial_size), 0);

    for (values, 0..) |value, index| {
        if (value == .null_value) schema.setNull(bytes.items, index);
        if (width) |size| {
            if (value != .null_value) schema.writeFixed(value, bytes.items[null_size + index * size ..]);
        } else {
            format.write(u32, bytes.items[null_size + index * 4 ..], try format.length(bytes.items.len - null_size));
            if (value != .null_value) try bytes.appendSlice(allocator, schema.variable(value));
        }
    }
    if (width == null) {
        format.write(u32, bytes.items[null_size + values.len * 4 ..], try format.length(bytes.items.len - null_size));
    }
    return store.putObject(.column, bytes.items);
}

pub fn change(
    store: *Store,
    allocator: Allocator,
    current: Layout,
    schema_hash: Hash,
    old: ?Group,
    slot: Slot,
    row: ?[]const Value,
) Error!?Hash {
    const old_mask = if (old) |group| group.mask else 0;
    const mask = if (row != null) old_mask | bit(slot) else old_mask & ~bit(slot);
    if (mask == 0) return null;

    const previous = if (old) |group|
        if (std.mem.eql(u8, &group.schema_hash, &schema_hash))
            current
        else
            try schema.load(store, allocator, group.schema_hash)
    else
        null;
    var manifest: format.Bytes = .empty;
    try manifest.appendSlice(allocator, &schema_hash);
    try format.append(u64, &manifest, allocator, mask);
    for (current.fields, 0..) |field, field_index| {
        var scratch = std.heap.ArenaAllocator.init(store.allocator);
        defer scratch.deinit();
        const old_column = if (old) |group|
            try project(store, scratch.allocator(), group, previous.?, field)
        else
            null;

        var values: [group_size]Value = undefined;
        var used: usize = 0;
        var remaining = mask;
        while (remaining != 0) : (remaining &= remaining - 1) {
            const position: Slot = @intCast(@ctz(remaining));
            values[used] = if (position == slot)
                row.?[field_index]
            else
                try old_column.?.get(rank(old_mask, position));
            used += 1;
        }
        const hash = try saveColumn(store, store.allocator, field.kind, values[0..used]);
        try manifest.appendSlice(allocator, &hash);
    }
    return try store.putObject(.column_group, manifest.items);
}

test "column slot rank counts occupied positions strictly below the slot" {
    const mask = bit(0) | bit(1) | bit(63);
    try std.testing.expectEqual(0, rank(mask, 0));
    try std.testing.expectEqual(2, rank(mask, 63));
}
