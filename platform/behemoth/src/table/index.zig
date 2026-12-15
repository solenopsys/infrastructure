const std = @import("std");
const schema = @import("../entities/schema.zig");
const format = @import("../storage/format.zig");
const tuple = @import("../storage/tuple.zig");
const KV = @import("../kv/kv.zig").KV;
const Hash = @import("../storage/blocks.zig").Hash;
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;

pub const Direction = enum(u8) { asc, desc };
pub const Collation = enum(u8) { binary, ascii_nocase };

pub const Column = struct {
    field: u32,
    direction: Direction = .asc,
    collation: Collation = .binary,
    /// Dotted path of object keys. Missing or JSON null produces a NULL key.
    json_path: []const u8 = "",

    pub fn append(self: Column, temp: Allocator, key: *format.Bytes, value: schema.Value) Error!void {
        var part = tuple.fromValue(value);
        if (self.collation == .ascii_nocase and part == .text) {
            const folded = try temp.dupe(u8, part.text);
            for (folded) |*byte| byte.* = std.ascii.toLower(byte.*);
            part = .{ .text = folded };
        }
        try tuple.appendPart(key, temp, part, self.direction == .desc);
    }

    pub fn cell(self: Column, temp: Allocator, value: schema.Value) Error!schema.Value {
        if (self.json_path.len == 0 or value == .null_value) return value;
        if (value != .text) return error.InvalidValue;
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, temp, value.text, .{}) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidValue,
        };
        var node = parsed;
        var path = std.mem.splitScalar(u8, self.json_path, '.');
        while (path.next()) |part| {
            if (node != .object) return .null_value;
            node = node.object.get(part) orelse return .null_value;
        }
        return switch (node) {
            .null => .null_value,
            .bool => |v| .{ .boolean = v },
            .integer => |v| .{ .int = v },
            .float => |v| .{ .float = v },
            .string => |v| .{ .text = v },
            else => return error.InvalidValue,
        };
    }
};

pub const Definition = struct {
    name: []const u8,
    columns: []const Column,
    unique: bool = false,
    where_not_null: []const u32 = &.{},

    /// Encodes leading values for range boundaries and index split keys.
    pub fn prefix(self: Definition, allocator: Allocator, values: []const schema.Value) Error![]u8 {
        if (values.len > self.columns.len) return error.InvalidValue;
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var bytes: format.Bytes = .empty;
        for (self.columns[0..values.len], values) |col, value| try col.append(temp, &bytes, value);
        return allocator.dupe(u8, bytes.items);
    }
};

pub const Config = struct {
    definition: Definition,
    partitions: KV.Options = .{},
};

pub const Index = struct {
    definition: Definition,
    root: Hash,

    pub fn validate(self: Definition, layout: schema.Layout, primary: bool) Error!void {
        if ((self.name.len == 0) != primary or !std.unicode.utf8ValidateSlice(self.name)) return error.InvalidSchema;
        if (self.columns.len == 0) return error.InvalidSchema;
        for (self.columns, 0..) |col, i| {
            const field = layout.fields[layout.find(col.field) orelse return error.UnknownField];
            if (primary and (field.nullable or col.json_path.len != 0 or col.collation != .binary)) return error.InvalidSchema;
            if ((col.collation != .binary or col.json_path.len != 0) and field.kind != .text) return error.InvalidSchema;
            for (self.columns[0..i]) |old| {
                if (old.field == col.field and std.mem.eql(u8, old.json_path, col.json_path)) return error.InvalidSchema;
            }
            if (col.json_path.len != 0) {
                var parts = std.mem.splitScalar(u8, col.json_path, '.');
                while (parts.next()) |part| if (part.len == 0) return error.InvalidSchema;
            }
        }
        for (self.where_not_null) |field| _ = layout.find(field) orelse return error.UnknownField;
    }

    pub const Encoded = struct { bytes: []const u8, unique: bool };

    pub fn key(self: Index, temp: Allocator, layout: schema.Layout, row: []const schema.Value, id: u64) Error!?Encoded {
        for (self.definition.where_not_null) |field| {
            if (row[layout.find(field).?] == .null_value) return null;
        }
        var bytes: format.Bytes = .empty;
        var unique = self.definition.unique;
        for (self.definition.columns) |col| {
            const value = try col.cell(temp, row[layout.find(col.field).?]);
            if (value == .null_value) unique = false;
            try col.append(temp, &bytes, value);
        }
        if (!unique) try tuple.appendPart(&bytes, temp, .{ .unsigned = id }, false);
        return .{ .bytes = bytes.items, .unique = unique };
    }

    pub fn write(self: Index, temp: Allocator, out: *format.Bytes) Error!void {
        try out.appendSlice(temp, &self.root);
        const d = self.definition;
        try out.append(temp, @intFromBool(d.unique));
        try appendText(temp, out, d.name);
        try format.append(u32, out, temp, try format.length(d.columns.len));
        for (d.columns) |col| {
            try format.append(u32, out, temp, col.field);
            try out.append(temp, @backingInt(col.direction));
            try out.append(temp, @backingInt(col.collation));
            try appendText(temp, out, col.json_path);
        }
        try format.append(u32, out, temp, try format.length(d.where_not_null.len));
        for (d.where_not_null) |field| try format.append(u32, out, temp, field);
    }

    pub fn read(temp: Allocator, parser: *format.Reader) Error!Index {
        const root = (try parser.take(32))[0..32].*;
        const unique = switch (try parser.int(u8)) {
            0 => false,
            1 => true,
            else => return error.BadFormat,
        };
        const name = try parser.take(try parser.int(u32));
        const count = try parser.int(u32);
        if (count > parser.remaining.len / 10) return error.BadFormat;
        const cols = try temp.alloc(Column, count);
        for (cols) |*col| {
            col.* = .{
                .field = try parser.int(u32),
                .direction = try format.tag(Direction, try parser.int(u8)),
                .collation = try format.tag(Collation, try parser.int(u8)),
                .json_path = try parser.take(try parser.int(u32)),
            };
        }
        const filter_count = try parser.int(u32);
        if (filter_count > parser.remaining.len / 4) return error.BadFormat;
        const filters = try temp.alloc(u32, filter_count);
        for (filters) |*field| field.* = try parser.int(u32);
        return .{ .root = root, .definition = .{ .name = name, .columns = cols, .where_not_null = filters, .unique = unique } };
    }
};

fn appendText(temp: Allocator, out: *format.Bytes, text: []const u8) Error!void {
    try format.append(u32, out, temp, try format.length(text.len));
    try out.appendSlice(temp, text);
}

test "JSON index extraction handles missing paths and preserves numeric values" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const col = Column{ .field = 1, .json_path = "a.b" };
    try t.expectEqual(.null_value, try col.cell(arena.allocator(), .{ .text = "{}" }));
    try t.expectEqual(3, (try col.cell(arena.allocator(), .{ .text = "{\"a\":{\"b\":3}}" })).int);
    try t.expectError(error.InvalidValue, col.cell(arena.allocator(), .{ .text = "{" }));
}
