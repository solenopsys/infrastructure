//! Native tables owned by one service. The service KV is the atomic directory
//! of table snapshots, migrations and retry receipts. A row address is an ORM
//! slot, not the application's external ID.
const std = @import("std");
const db = @import("behemoth");
const Allocator = std.mem.Allocator;
const prefix = "\x00t";
const document = db.Field{ .id = 1, .name = "document", .kind = .text };
const Kind = @TypeOf(document.kind);

fn fieldKind(value: std.json.Value) !Kind {
    if (value != .string) return error.Invalid;
    const kind = std.meta.stringToEnum(Kind, value.string) orelse return error.Invalid;
    return switch (kind) {
        .text, .int, .float, .boolean => kind,
        else => error.Invalid,
    };
}

pub fn validate(schemas: std.json.Value) !void {
    if (schemas == .null) return;
    if (schemas != .object) return error.Invalid;
    for (schemas.object.keys(), schemas.object.values()) |name, columns| {
        if (!@import("service_data.zig").nameValid(name) or columns != .object or columns.object.count() > 32) return error.Invalid;
        for (columns.object.keys(), columns.object.values()) |field, kind| {
            if (!@import("service_data.zig").nameValid(field) or std.mem.eql(u8, field, document.name)) return error.Invalid;
            _ = try fieldKind(kind);
        }
    }
}

fn createFields(a: Allocator, columns: ?std.json.Value) ![]const db.Field {
    const spec = columns orelse return &.{document};
    const fields = try a.alloc(db.Field, spec.object.count() + 1);
    fields[0] = document;
    for (spec.object.keys(), spec.object.values(), 2..) |name, kind, id| {
        fields[id - 1] = .{ .id = @intCast(id), .name = name, .kind = try fieldKind(kind), .nullable = true };
    }
    return fields;
}

fn encode(a: Allocator, value: std.json.Value, schema: []const db.Field) !?[]const db.Value {
    if (value == .null) return null;
    const values = try a.alloc(db.Value, schema.len);
    values[0] = .{ .text = try std.json.Stringify.valueAlloc(a, value, .{}) };
    for (schema[1..], values[1..]) |field, *dest| {
        dest.* = .null_value;
        if (value != .object) continue;
        const v = value.object.get(field.name) orelse continue;
        if (field.kind == .boolean and v == .bool) dest.* = .{ .boolean = v.bool };
        if (field.kind == .text and v == .string) dest.* = .{ .text = v.string };
        if (field.kind == .int and v == .integer) dest.* = .{ .int = v.integer };
        if (field.kind == .float and v == .float) dest.* = .{ .float = v.float };
        if (field.kind == .float and v == .integer) dest.* = .{ .float = @floatFromInt(v.integer) };
    }
    return values;
}

pub fn stage(a: Allocator, directory: *db.KV, records: std.json.Value, layout: db.Table.Layout, schemas: std.json.Value) !void {
    const Group = struct {
        table: db.Table,
        fields: []const db.Field,
        changes: std.ArrayList(db.Table.Change) = .empty,
    };
    var groups: std.StringHashMapUnmanaged(Group) = .empty;
    for (records.object.keys(), records.object.values()) |key, value| {
        if (!std.mem.startsWith(u8, key, "r_")) continue;
        const split = std.mem.lastIndexOfScalar(u8, key, '_').?;
        if (split <= 2) return error.Invalid;
        const slot = std.fmt.parseUnsigned(u32, key[split + 1 ..], 10) catch return error.Invalid;
        const name = key[2..split];
        const path = try std.mem.concat(a, u8, &.{ prefix, name });
        const entry = try groups.getOrPut(a, path);
        const group = entry.value_ptr;
        if (!entry.found_existing) {
            const columns = if (schemas == .object) schemas.object.get(name) else null;
            if (try directory.get(a, path)) |ref| {
                if (ref.len != 32) return error.BadFormat;
                const table = try db.Table.open(directory.store, ref[0..32].*);
                if (table.layout() != layout) return error.Invalid;
                const fields = try table.readFields(a);
                // Older services may omit the projection. Keep their persisted field order.
                if (columns) |spec| {
                    if (fields.len != spec.object.count() + 1) return error.Invalid;
                    for (fields[1..]) |field| {
                        const kind = spec.object.get(field.name) orelse return error.Invalid;
                        if (field.kind != try fieldKind(kind)) return error.Invalid;
                    }
                }
                group.* = .{ .table = table, .fields = fields };
            } else {
                const fields = try createFields(a, columns);
                group.* = .{ .table = try db.Table.create(directory.store, .{ .layout = layout, .partition_width = 128 }, fields), .fields = fields };
            }
        }
        try group.changes.append(a, .{ .id = slot, .values = try encode(a, value, group.fields) });
    }
    var it = groups.iterator();
    while (it.next()) |entry| {
        const group = entry.value_ptr;
        try group.table.applyBatch(group.changes.items);
        try directory.put(entry.key_ptr.*, &group.table.snapshot);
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
