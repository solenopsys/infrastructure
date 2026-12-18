//! Execute precompiled, parameterized SQL plans over Behemoth row tables.
//! Table snapshots and the retry result become visible in one directory commit.
const std = @import("std");
const db = @import("behemoth");
const data = @import("service_data.zig");
const A = std.mem.Allocator;
const Str = []const u8;
const Table = db.IndexedTable;
const Query = data.Query;
const Writer = std.Io.Writer;
const schema_key = "\x00schema";
const Index = struct { name: Str, fields: []const Str };
const Reference = struct { field: Str, parent: Str };
const Spec = struct {
    name: Str,
    fields: []const Str,
    indexes: []const Index = &.{},
    reference: ?Reference = null,
    fn field(self: Spec, name: Str) !u32 {
        for (self.fields, 1..) |f, n| if (eq(f, name)) return @intCast(n);
        return error.Invalid;
    }
    fn open(self: Spec, a: A, dir: db.KV) !Table {
        const ref = try dir.get(a, self.name) orelse return error.NotFound;
        if (ref.len != 32) return error.BadFormat;
        return Table.open(dir.store, ref[0..32].*);
    }
};
const Schema = struct {
    version: Str,
    tables: []const Spec,
    fn find(self: Schema, name: Str) !Spec {
        for (self.tables) |s| if (eq(s.name, name)) return s;
        return error.Invalid;
    }
    fn read(a: A, dir: db.KV, key: Str) !Schema {
        const bytes = try dir.get(a, schema_key) orelse return error.NotFound;
        const schema = try std.json.parseFromSliceLeaky(Schema, a, bytes, .{});
        if (!eq(schema.version, key)) return error.Conflict;
        return schema;
    }
};
const Plan = struct {
    kind: enum { create, insert, update, delete, select, count },
    table: Str = "",
    fields: []const Str = &.{},
    filter: Str = "",
    order: []const Str = &.{},
    join: Str = "",
    tables: []const Spec = &.{},
};
const Request = struct { plan: Plan, rows: []const []const Str = &.{} };
fn eq(x: Str, y: Str) bool {
    return std.mem.eql(u8, x, y);
}
fn parse(a: A, q: Query) !Request {
    const req = std.json.parseFromValueLeaky(Request, a, q.value, .{}) catch return error.Invalid;
    if ((q.op == .sqlRead) != (req.plan.kind == .select or req.plan.kind == .count)) return error.Invalid;
    return req;
}
pub fn validate(q: Query) !void {
    if (q.value != .object or q.operationId.len > 128 or !data.nameValid(q.key) or q.limit > 100 or q.offset > 1000000) return error.Invalid;
}
fn migrate(a: A, dir: *db.KV, q: Query, p: Plan) !Str {
    const schema = Schema{ .version = q.key, .tables = p.tables };
    if (p.tables.len == 0 or p.tables.len > 16) return error.Invalid;
    const encoded = try std.json.Stringify.valueAlloc(a, schema, .{});
    if (try dir.get(a, schema_key)) |prior| {
        if (!eq(encoded, prior)) return error.Conflict;
        return "0";
    }
    for (p.tables, 0..) |spec, pos| {
        if (!data.nameValid(spec.name) or spec.fields.len == 0 or spec.fields.len > 32) return error.Invalid;
        for (p.tables[0..pos]) |other| if (eq(spec.name, other.name)) return error.Invalid;
        const fields = try a.alloc(db.Field, spec.fields.len);
        for (fields, spec.fields, 1..) |*f, name, id| {
            if (!data.nameValid(name)) return error.Invalid;
            f.* = .{ .id = @intCast(id), .name = name, .kind = .text };
        }
        if (spec.reference) |fk| {
            const parent = try schema.find(fk.parent);
            if (parent.reference != null or try spec.field(fk.field) == 1) return error.Invalid;
        }
        const indexes = try a.alloc(Table.IndexConfig, spec.indexes.len);
        for (indexes, spec.indexes) |*idx, index| {
            if (!data.nameValid(index.name) or index.fields.len == 0) return error.Invalid;
            const cols = try a.alloc(Table.IndexColumn, index.fields.len);
            for (cols, index.fields) |*col, name| col.* = .{ .field = try spec.field(name) };
            idx.* = .{ .definition = .{ .name = index.name, .columns = cols } };
        }
        const table = try Table.create(dir.store, .{ .table = .{ .layout = .row, .partition_width = 512 }, .primary_key = &.{.{ .field = 1 }}, .indexes = indexes }, fields);
        try dir.put(spec.name, &table.snapshot);
    }
    try dir.put(schema_key, encoded);
    return "1";
}
fn asRow(a: A, spec: Spec, values: []const db.Value) !Str {
    var obj: std.json.Value = .{ .object = .empty };
    for (spec.fields, values) |name, val| try obj.object.put(a, name, .{ .string = val.text });
    return std.json.Stringify.valueAlloc(a, obj, .{});
}
fn get(a: A, spec: Spec, table: Table, id: Str) !Str {
    var row = try table.get(a, .{ .primary = &.{.{ .text = id }} }, null) orelse return "null";
    defer row.deinit();
    return asRow(a, spec, row.values);
}
// Collect the matching internal keys from the original child snapshot.
// Publish one batch per child table, even for multi-parent deletes.
const Cascade = struct {
    alloc: A,
    edits: std.ArrayList(Table.Change) = .empty,
    fn visit(ctx: ?*anyopaque, _: db.Table.Route, id: u64, _: []const db.Value) db.Error!bool {
        const self: *Cascade = @ptrCast(@alignCast(ctx.?));
        try self.edits.append(self.alloc, .{ .delete = .{ .internal = id } });
        return true;
    }
};

fn write(a: A, dir: *db.KV, q: Query, r: Request) !Str {
    const p = r.plan;
    if (p.kind == .create) return migrate(a, dir, q, p);
    const schema = try Schema.read(a, dir.*, q.key);
    const spec = try schema.find(p.table);
    var table = try spec.open(a, dir.*);
    if (r.rows.len == 0 or r.rows.len > 256) return error.Invalid;
    for (r.rows) |row| {
        if (row.len == 0) return error.Invalid;
        for (row) |v| if (v.len > 512) return error.Invalid;
    }
    var reply: Str = undefined;
    switch (p.kind) {
        .insert => {
            if (spec.fields.len != p.fields.len) return error.Invalid;
            for (spec.fields, p.fields) |x, y| if (!eq(x, y)) return error.Invalid;
            const batch = try a.alloc(Table.Input, r.rows.len);
            const parent = if (spec.reference) |fk| try (try schema.find(fk.parent)).open(a, dir.*) else null;
            var checked: std.StringHashMapUnmanaged(void) = .empty;
            for (batch, r.rows) |*dest, row| {
                if (row.len != spec.fields.len) return error.Invalid;
                const cells = try a.alloc(db.Value, row.len);
                for (cells, row) |*c, v| c.* = .{ .text = v };
                if (spec.reference) |fk| {
                    const id = row[try spec.field(fk.field) - 1];
                    if (!(try checked.getOrPut(a, id)).found_existing and try parent.?.lookupId(&.{.{ .text = id }}) == null) return error.Invalid;
                }
                dest.* = .{ .values = cells, .on_conflict = .fail };
            }
            try table.putBatch(batch);
            reply = try std.fmt.allocPrint(a, "{d}", .{batch.len});
        },
        .update => {
            const row = r.rows[0];
            if (r.rows.len != 1 or p.fields.len == 0 or row.len != p.fields.len + 1 or try spec.field(p.filter) != 1) return error.Invalid;
            const id = row[row.len - 1];
            const cells = try a.alloc(Table.Cell, p.fields.len);
            for (cells, p.fields, row[0..p.fields.len]) |*cell, name, v| {
                const field = try spec.field(name);
                if (field == 1 or (spec.reference != null and eq(spec.reference.?.field, name))) return error.Invalid;
                cell.* = .{ .field = field, .value = .{ .text = v } };
            }
            try table.applyBatch(&.{.{ .patch = .{ .key = .{ .primary = &.{.{ .text = id }} }, .cells = cells } }}, null);
            reply = try get(a, spec, table, id);
        },
        .delete => {
            if (try spec.field(p.filter) != 1) return error.Invalid;
            const changes = try a.alloc(Table.Change, r.rows.len);
            const ids = try a.alloc(?u64, r.rows.len);
            for (changes, r.rows) |*change, row| {
                if (row.len != 1) return error.Invalid;
                const key = try a.alloc(db.Value, 1);
                key[0] = .{ .text = row[0] };
                change.* = .{ .delete = .{ .primary = key } };
            }
            try table.applyBatch(changes, ids);
            var removed: usize = 0;
            for (ids) |id| {
                if (id != null) removed += 1;
            }
            for (schema.tables) |child| {
                const fk = child.reference orelse continue;
                if (!eq(fk.parent, spec.name)) continue;
                var related = try child.open(a, dir.*);
                const field = try child.field(fk.field);
                var cascade = Cascade{ .alloc = a };
                for (r.rows, ids) |row, id| {
                    if (id != null) _ = try related.scan(.{ .where = &.{.{ .field = field, .op = .eq, .value = .{ .text = row[0] } }}, .select = &.{} }, &cascade, Cascade.visit);
                }
                if (cascade.edits.items.len != 0) {
                    try related.applyBatch(cascade.edits.items, null);
                    try dir.put(child.name, &related.snapshot);
                }
            }
            reply = try std.fmt.allocPrint(a, "{d}", .{removed});
        },
        else => return error.Invalid,
    }
    try dir.put(spec.name, &table.snapshot);
    return reply;
}
fn receipt(a: A, q: Query) !Str {
    return std.mem.concat(a, u8, &.{ "\x00result/", q.operationId });
}
fn fingerprint(a: A, q: Query) !db.Hash {
    var hash: db.Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(try std.json.Stringify.valueAlloc(a, .{ q.key, q.value }, .{}), &hash, .{});
    return hash;
}
pub fn apply(a: A, dir: *db.KV, q: Query, op: u64) !bool {
    const key = try receipt(a, q);
    if (q.operationId.len > 0 and try dir.get(a, key) != null) return false;
    var staged = dir.*;
    const payload = write(a, &staged, q, try parse(a, q)) catch |err| switch (err) {
        error.UniqueViolation, error.DuplicateKey, error.Conflict => return false,
        error.Invalid, error.InvalidSchema, error.InvalidValue, error.InvalidQuery, error.UnknownField, error.BlockTooLarge, error.NotFound => return false,
        else => return err,
    };
    const buffer = try a.alloc(u8, 40 + payload.len);
    std.mem.writeInt(u64, buffer[0..8], op, .little);
    buffer[8..40].* = try fingerprint(a, q);
    @memcpy(buffer[40..], payload);
    try staged.put(key, buffer);
    dir.* = staged;
    return true;
}
const Output = struct {
    spec: Spec,
    w: *Writer,
    parent: ?Str,
    first: bool = true,
    fn visit(ctx: ?*anyopaque, _: db.Table.Route, _: u64, values: []const db.Value) db.Error!bool {
        const out: *Output = @ptrCast(@alignCast(ctx.?));
        out.emit(values) catch return error.BlockTooLarge;
        return true;
    }
    fn emit(self: *Output, values: []const db.Value) !void {
        if (!self.first) try self.w.writeByte(',');
        self.first = false;
        if (self.parent) |row| try self.w.print("{{\"parent\":{s},\"row\":", .{row});
        try self.w.writeByte('{');
        for (self.spec.fields, values, 0..) |name, val, i| {
            if (i > 0) try self.w.writeByte(',');
            try self.w.print("\"{s}\":", .{name});
            try std.json.Stringify.value(val.text, .{}, self.w);
        }
        try self.w.writeByte('}');
        if (self.parent != null) try self.w.writeByte('}');
    }
};
fn skip(_: ?*anyopaque, _: db.Table.Route, _: u64, _: []const db.Value) db.Error!bool {
    return true;
}
pub fn result(a: A, dir: db.KV, q: Query, op: ?u64, w: *Writer) !void {
    if (q.op == .sqlWrite) {
        const rec = try dir.get(a, try receipt(a, q)) orelse return error.Conflict;
        if (rec.len < 40 or (q.operationId.len == 0 and op != std.mem.readInt(u64, rec[0..8], .little)) or !eq(rec[8..40], &(try fingerprint(a, q)))) return error.Conflict;
        return w.writeAll(rec[40..]);
    }
    const r = try parse(a, q);
    const p = r.plan;
    const schema = try Schema.read(a, dir, q.key);
    const spec = try schema.find(p.table);
    const table = try spec.open(a, dir);
    var pred: [1]Table.Predicate = undefined;
    const filtered = p.filter.len != 0;
    if (filtered) {
        if (r.rows.len != 1 or r.rows[0].len != 1) return error.Invalid;
        const id = r.rows[0][0];
        const field = try spec.field(p.filter);
        if (field == 1 and p.kind == .select and p.join.len == 0) return w.writeAll(try get(a, spec, table, id));
        pred[0] = .{ .field = field, .op = .eq, .value = .{ .text = id } };
    }
    const order = try a.alloc(Table.IndexColumn, p.order.len);
    for (order, p.order) |*col, name| col.* = .{ .field = try spec.field(name) };
    var out = Output{ .spec = spec, .w = w, .parent = null };
    if (p.join.len > 0) {
        const fk = spec.reference orelse return error.Invalid;
        if (!eq(p.join, fk.parent) or !eq(p.filter, fk.field)) return error.Invalid;
        const parent = try schema.find(fk.parent);
        out.parent = try get(a, parent, try parent.open(a, dir), r.rows[0][0]);
        if (eq(out.parent.?, "null")) return w.writeAll("[]");
    }
    const explain = eq(q.prefix, "analyze");
    const count = p.kind == .count;
    if (!count and !explain) try w.writeByte('[');
    const stats = try table.scan(.{ .where = if (filtered) &pred else &.{}, .order_by = order, .offset = q.offset, .limit = if (count) null else q.limit, .select = if (count) &.{} else null }, &out, if (count or explain) skip else Output.visit);
    if (explain) return std.json.Stringify.value(stats, .{}, w);
    if (count) return w.print("{d}", .{stats.matched});
    try w.writeByte(']');
}
