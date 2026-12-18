//! Native tables owned by one service. The service KV is the atomic directory
//! of table snapshots, migrations and retry receipts. A row address is an ORM
//! slot, not the application's external ID.
const std = @import("std");
const db = @import("behemoth");
const Allocator = std.mem.Allocator;
const prefix = "\x00t";
const fields = [_]db.Field{
    .{ .id = 1, .name = "document", .kind = .text },
    .{ .id = 2, .name = "id", .kind = .text, .nullable = true },
    .{ .id = 3, .name = "status", .kind = .text, .nullable = true },
    .{ .id = 4, .name = "updatedAt", .kind = .text, .nullable = true },
};
const measures = [_]db.Field{
    .{ .id = 1, .name = "document", .kind = .text },
    .{ .id = 2, .name = "ts", .kind = .int, .nullable = true },
    .{ .id = 3, .name = "device_id", .kind = .text, .nullable = true },
    .{ .id = 4, .name = "param", .kind = .text, .nullable = true },
    .{ .id = 5, .name = "value", .kind = .float, .nullable = true },
};
fn encode(a: Allocator, value: std.json.Value, schema: []const db.Field) !?[]const db.Value {
    if (value == .null) return null;
    const values = try a.alloc(db.Value, schema.len);
    values[0] = .{ .text = try std.json.Stringify.valueAlloc(a, value, .{}) };
    for (schema[1..], values[1..]) |field, *dest| {
        dest.* = .null_value;
        if (value != .object) continue;
        const v = value.object.get(field.name) orelse continue;
        if (field.kind == .text and v == .string) dest.* = .{ .text = v.string };
        if (field.kind == .int and v == .integer) dest.* = .{ .int = v.integer };
        if (field.kind == .float and v == .float) dest.* = .{ .float = v.float };
        if (field.kind == .float and v == .integer) dest.* = .{ .float = @floatFromInt(v.integer) };
    }
    return values;
}

pub fn stage(a: Allocator, directory: *db.KV, records: std.json.Value, layout: db.Table.Layout) !void {
    const schema: []const db.Field = if (layout == .column) &measures else &fields;
    var groups: std.StringHashMapUnmanaged(std.ArrayList(db.Table.Change)) = .empty;
    for (records.object.keys(), records.object.values()) |key, value| {
        if (!std.mem.startsWith(u8, key, "r_")) continue;
        const split = std.mem.lastIndexOfScalar(u8, key, '_').?;
        if (split <= 2) return error.Invalid;
        const slot = std.fmt.parseUnsigned(u32, key[split + 1 ..], 10) catch return error.Invalid;
        const group = try groups.getOrPut(a, key[2..split]);
        if (!group.found_existing) group.value_ptr.* = .empty;
        try group.value_ptr.append(a, .{ .id = slot, .values = try encode(a, value, schema) });
    }
    var it = groups.iterator();
    while (it.next()) |group| {
        const key = try std.mem.concat(a, u8, &.{ prefix, group.key_ptr.* });
        var table = if (try directory.get(a, key)) |ref|
            try db.Table.open(directory.store, ref[0..32].*)
        else
            try db.Table.create(directory.store, .{ .layout = layout, .partition_width = 128 }, schema);
        if (table.layout() != layout) return error.Invalid;
        try table.applyBatch(group.value_ptr.items);
        try directory.put(key, &table.snapshot);
    }
}

const Reader = struct {
    store: *db.Store,
    out: *std.Io.Writer,
    first: bool,
    name: []const u8 = "",
    fn visit(raw: ?*anyopaque, _: db.KV.Route, key: []const u8, value: []const u8) db.Error!bool {
        const self: *Reader = @ptrCast(@alignCast(raw.?));
        if (value.len != 32) return error.BadFormat;
        self.name = key[prefix.len..];
        const table = try db.Table.open(self.store, value[0..32].*);
        _ = try table.scan(.{ .select = &.{1} }, self, row);
        return true;
    }
    fn row(raw: ?*anyopaque, _: db.Table.Route, id: u64, values: []const db.Value) db.Error!bool {
        const self: *Reader = @ptrCast(@alignCast(raw.?));
        self.out.print("{s}\"r_{s}_{d}\":{s}", .{ if (self.first) @as([]const u8, "") else ",", self.name, id, values[0].text }) catch return error.BlockTooLarge;
        self.first = false;
        return true;
    }
};
pub fn read(directory: db.KV, w: *std.Io.Writer, first: bool) !void {
    var reader = Reader{ .store = directory.store, .out = w, .first = first };
    _ = try directory.scan(.{ .keys = .{ .prefix = prefix } }, &reader, Reader.visit);
}
