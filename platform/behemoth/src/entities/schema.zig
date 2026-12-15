const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const Allocator = std.mem.Allocator;
const Error = @import("../errors.zig").Error;

pub const Type = enum(u8) { boolean = 1, int, uint, float, text, bytes };

pub const Value = union(enum) {
    null_value,
    boolean: bool,
    int: i64,
    uint: u64,
    float: f64,
    text: []const u8,
    bytes: []const u8,

    pub fn eql(a: Value, b: Value) bool {
        return switch (a) {
            .null_value => b == .null_value,
            .boolean => |x| b == .boolean and x == b.boolean,
            .int => |x| b == .int and x == b.int,
            .uint => |x| b == .uint and x == b.uint,
            .float => |x| b == .float and @as(u64, @bitCast(x)) == @as(u64, @bitCast(b.float)),
            .text => |x| b == .text and std.mem.eql(u8, x, b.text),
            .bytes => |x| b == .bytes and std.mem.eql(u8, x, b.bytes),
        };
    }
};

pub const Field = struct {
    id: u32,
    name: []const u8,
    kind: Type,
    nullable: bool = false,
    default: ?Value = null,

    pub fn accepts(self: Field, value: Value) bool {
        return switch (value) {
            .null_value => self.nullable,
            .boolean => self.kind == .boolean,
            .int => self.kind == .int,
            .uint => self.kind == .uint,
            .float => self.kind == .float,
            .text => |text| self.kind == .text and std.unicode.utf8ValidateSlice(text),
            .bytes => self.kind == .bytes,
        };
    }

    pub fn missing(self: Field) Error!Value {
        if (self.default) |value| return value;
        if (self.nullable) return .null_value;
        return error.InvalidSchemaChange;
    }
};

pub const Layout = struct {
    fields: []Field,
    offsets: []usize,
    slots: std.AutoHashMapUnmanaged(u32, usize) = .empty,
    row_header: usize,
    previous: ?blocks.Hash,

    pub fn find(self: Layout, id: u32) ?usize {
        return self.slots.get(id);
    }
};

pub fn width(kind: Type) ?usize {
    return switch (kind) {
        .boolean => 1,
        .int, .uint, .float => 8,
        .text, .bytes => null,
    };
}

pub fn variable(value: Value) []const u8 {
    return switch (value) {
        .text => |bytes| bytes,
        .bytes => |bytes| bytes,
        else => unreachable,
    };
}

pub fn copyValue(temp: Allocator, value: Value) Error!Value {
    return switch (value) {
        .text => |bytes| .{ .text = try temp.dupe(u8, bytes) },
        .bytes => |bytes| .{ .bytes = try temp.dupe(u8, bytes) },
        else => value,
    };
}

pub fn writeFixed(value: Value, bytes: []u8) void {
    switch (value) {
        .boolean => |flag| bytes[0] = @intFromBool(flag),
        .int => |number| format.write(i64, bytes, number),
        .uint => |number| format.write(u64, bytes, number),
        .float => |number| format.write(u64, bytes, @bitCast(number)),
        else => unreachable,
    }
}

pub fn decode(kind: Type, bytes: []const u8) Error!Value {
    if (width(kind)) |size| {
        if (bytes.len != size) return error.BadFormat;
    }
    return switch (kind) {
        .boolean => if (bytes[0] <= 1) .{ .boolean = bytes[0] != 0 } else error.BadFormat,
        .int => .{ .int = try format.read(i64, bytes) },
        .uint => .{ .uint = try format.read(u64, bytes) },
        .float => .{ .float = @bitCast(try format.read(u64, bytes)) },
        .text => .{ .text = bytes },
        .bytes => .{ .bytes = bytes },
    };
}

pub fn save(store: *blocks.Store, temp: Allocator, fields: []const Field, previous: ?blocks.Hash) Error!blocks.Hash {
    var names: std.StringHashMapUnmanaged(void) = .empty;
    var ids: std.AutoHashMapUnmanaged(u32, void) = .empty;
    var bytes: format.Bytes = .empty;
    try bytes.append(temp, @intFromBool(previous != null));
    if (previous) |hash| try bytes.appendSlice(temp, &hash);
    try format.append(u32, &bytes, temp, try format.length(fields.len));
    for (fields) |field| {
        if (field.name.len == 0 or !std.unicode.utf8ValidateSlice(field.name)) return error.InvalidSchema;
        if ((try ids.getOrPut(temp, field.id)).found_existing) return error.InvalidSchema;
        if ((try names.getOrPut(temp, field.name)).found_existing) return error.InvalidSchema;
        try format.append(u32, &bytes, temp, field.id);
        try bytes.append(temp, @backingInt(field.kind));
        try bytes.append(temp, @intFromBool(field.nullable));
        try format.append(u32, &bytes, temp, try format.length(field.name.len));
        try bytes.appendSlice(temp, field.name);
        if (field.default) |value| {
            if (!field.accepts(value)) return error.InvalidSchema;
            if (value == .null_value) {
                try bytes.append(temp, 1);
            } else {
                try bytes.append(temp, 2);
                if (width(field.kind)) |size| {
                    try format.append(u32, &bytes, temp, @intCast(size));
                    writeFixed(value, try bytes.addManyAsSlice(temp, size));
                } else {
                    const data = variable(value);
                    try format.append(u32, &bytes, temp, try format.length(data.len));
                    try bytes.appendSlice(temp, data);
                }
            }
        } else {
            try bytes.append(temp, 0);
        }
    }
    return store.putObject(.schema, bytes.items);
}

pub fn load(store: *blocks.Store, temp: Allocator, hash: blocks.Hash) Error!Layout {
    var reader: format.Reader = .{ .remaining = try store.readObject(temp, .schema, hash) };
    const previous: ?blocks.Hash = switch (try reader.int(u8)) {
        0 => null,
        1 => (try reader.take(32))[0..32].*,
        else => return error.BadFormat,
    };
    const count = try reader.int(u32);
    if (count > reader.remaining.len / 11) return error.BadFormat;
    var result: Layout = .{
        .fields = try temp.alloc(Field, count),
        .offsets = try temp.alloc(usize, count),
        .row_header = bitmapSize(count),
        .previous = previous,
    };
    for (result.fields, result.offsets, 0..) |*field, *offset, index| {
        const id = try reader.int(u32);
        const kind = try format.tag(Type, try reader.int(u8));
        const nullable = try reader.int(u8);
        if (nullable > 1) return error.BadFormat;
        const name = try reader.take(try reader.int(u32));
        const default: ?Value = switch (try reader.int(u8)) {
            0 => null,
            1 => .null_value,
            2 => try decode(kind, try reader.take(try reader.int(u32))),
            else => return error.BadFormat,
        };
        field.* = .{ .id = id, .name = name, .kind = kind, .nullable = nullable == 1, .default = default };
        if (default) |value| {
            if (!field.accepts(value)) return error.BadFormat;
        }
        const entry = try result.slots.getOrPut(temp, id);
        if (entry.found_existing) return error.BadFormat;
        entry.value_ptr.* = index;
        offset.* = result.row_header;
        result.row_header += width(kind) orelse 8;
    }
    try reader.done();
    return result;
}

pub fn alter(store: *blocks.Store, temp: Allocator, old_hash: blocks.Hash, fields: []const Field, has_rows: bool) Error!blocks.Hash {
    const previous = try load(store, temp, old_hash);
    var added: std.AutoHashMapUnmanaged(u32, void) = .empty;
    for (fields) |field| {
        if (previous.find(field.id)) |index| {
            const old = previous.fields[index];
            if (field.kind != old.kind or (old.nullable and !field.nullable)) return error.InvalidSchemaChange;
            if (old.default) |value| {
                if (!value.eql(field.default orelse return error.InvalidSchemaChange)) return error.InvalidSchemaChange;
            } else if (field.default != null) return error.InvalidSchemaChange;
        } else {
            if (has_rows) _ = try field.missing();
            try added.put(temp, field.id, {});
        }
    }
    var older = previous.previous;
    while (added.count() != 0) {
        const hash = older orelse break;
        var scratch = std.heap.ArenaAllocator.init(store.allocator);
        defer scratch.deinit();
        const layout = try load(store, scratch.allocator(), hash);
        for (layout.fields) |field| {
            if (added.contains(field.id)) return error.InvalidSchemaChange;
        }
        older = layout.previous;
    }
    return save(store, temp, fields, old_hash);
}

fn bitmapSize(count: usize) usize {
    return (count + 7) / 8;
}

pub fn setNull(map: []u8, index: usize) void {
    const bit: u3 = @intCast(index % 8);
    map[index / 8] |= @as(u8, 1) << bit;
}

pub fn isNull(map: []const u8, index: usize) bool {
    const bit: u3 = @intCast(index % 8);
    return map[index / 8] & (@as(u8, 1) << bit) != 0;
}

pub fn validate(layout: Layout, values: []const Value) Error!void {
    if (layout.fields.len != values.len) return error.InvalidValue;
    for (layout.fields, values) |field, value| {
        if (!field.accepts(value)) return error.InvalidValue;
    }
}

pub fn encodeRow(temp: Allocator, layout: Layout, values: []const Value) Error![]const u8 {
    var bytes: format.Bytes = .empty;
    @memset(try bytes.addManyAsSlice(temp, layout.row_header), 0);
    for (layout.fields, layout.offsets, values, 0..) |field, offset, value, index| {
        if (value == .null_value) {
            setNull(bytes.items, index);
        } else if (width(field.kind) != null) {
            writeFixed(value, bytes.items[offset..]);
        } else {
            const data = variable(value);
            format.write(u32, bytes.items[offset..], try format.length(bytes.items.len));
            format.write(u32, bytes.items[offset + 4 ..], try format.length(data.len));
            try bytes.appendSlice(temp, data);
        }
    }
    return bytes.items;
}

pub fn readCell(layout: Layout, row: []const u8, index: usize) Error!Value {
    if (row.len < layout.row_header) return error.BadFormat;
    if (isNull(row, index)) return .null_value;
    const kind = layout.fields[index].kind;
    const offset = layout.offsets[index];
    if (width(kind)) |size| return decode(kind, row[offset..][0..size]);
    const start = try format.read(u32, row[offset..]);
    const len = try format.read(u32, row[offset + 4 ..]);
    if (start < layout.row_header or start > row.len or len > row.len - start) return error.BadFormat;
    return decode(kind, row[start..][0..len]);
}

pub fn selectFields(temp: Allocator, current: Layout, projection: ?[]const u32) Error![]usize {
    const selection = try temp.alloc(usize, if (projection) |ids| ids.len else current.fields.len);
    if (projection) |ids| {
        for (selection, ids) |*index, id| index.* = current.find(id) orelse return error.UnknownField;
    } else {
        for (selection, 0..) |*index, i| index.* = i;
    }
    return selection;
}

pub fn readTable(
    store: *blocks.Store,
    temp: Allocator,
    hash: blocks.Hash,
    current: Layout,
    selected: []const usize,
    entry: []const u8,
    values: []Value,
) Error!void {
    const row = try openRow(store, temp, hash, current, entry);
    for (selected, values) |index, *value| value.* = try row.get(index, current.fields[index]);
}

pub const RowView = struct {
    layout: Layout,
    bytes: []const u8,
    current_schema: bool,

    pub fn get(self: RowView, index: usize, field: Field) Error!Value {
        if (self.current_schema) return readCell(self.layout, self.bytes, index);
        if (self.layout.find(field.id)) |old| {
            if (self.layout.fields[old].kind != field.kind) return error.BadFormat;
            return readCell(self.layout, self.bytes, old);
        }
        return field.missing();
    }
};

pub fn openRow(store: *blocks.Store, temp: Allocator, hash: blocks.Hash, current: Layout, entry: []const u8) Error!RowView {
    if (entry.len < 32) return error.BadFormat;
    const stored_hash = entry[0..32].*;
    const current_schema = std.mem.eql(u8, &hash, &stored_hash);
    const layout = if (current_schema) current else try load(store, temp, stored_hash);
    const bytes = try store.readRef(temp, entry[32..]);
    return .{ .layout = layout, .bytes = bytes, .current_schema = current_schema };
}

pub fn storeRow(store: *blocks.Store, temp: Allocator, hash: blocks.Hash, layout: Layout, row: []const Value) Error![]const u8 {
    const bytes = try encodeRow(temp, layout, row);
    const reference = try store.putRef(temp, bytes, 992);
    const entry = try temp.alloc(u8, @sizeOf(blocks.Hash) + reference.len);
    @memcpy(entry[0..32], &hash);
    @memcpy(entry[32..], reference);
    return entry;
}

test "schema values retain binary and signed numeric representation" {
    var raw: [8]u8 = undefined;
    const negative = Value{ .int = std.math.minInt(i64) };
    writeFixed(negative, &raw);
    try std.testing.expect(negative.eql(try decode(.int, &raw)));
    try std.testing.expectError(error.BadFormat, decode(.int, raw[0..7]));
    try std.testing.expect(!(Value{ .text = "x" }).eql(.{ .bytes = "x" }));
}
