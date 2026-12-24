//! Append-only column entities. The table snapshot, high watermarks and
//! idempotency receipts are published via one service-scoped KV root.
const std = @import("std");
const db = @import("behemoth");
const data = @import("service_data.zig");
const tables = @import("service_tables.zig");
const A = std.mem.Allocator;
const J = std.json.Value;
const Query = data.Query;
const W = std.Io.Writer;
const meta_key = "\x00columns";
const Meta = struct {
    snapshot: db.Hash,
    count: u64 = 0,
    sealed: u64 = 0,
    created: u64,
    previous: u32 = 0,
    version: u32,
    affected: u64 = 0,
    fn read(a: A, dir: db.KV) !?Meta {
        const bytes = try dir.get(a, meta_key) orelse return null;
        return try std.json.parseFromSliceLeaky(Meta, a, bytes, .{});
    }
};
fn fieldsFor(a: A, q: Query) ![]db.Field {
    const spec = q.schemas.object.get(q.entity) orelse return error.Invalid;
    const fields = try a.alloc(db.Field, spec.object.count());
    for (fields, spec.object.keys(), spec.object.values(), 1..) |*field, name, kind, i| {
        field.* = .{ .id = @intCast(i), .name = name, .kind = std.meta.stringToEnum(db.Type, kind.string) orelse return error.Invalid };
    }
    return fields;
}
fn version(q: Query) !u32 {
    return std.fmt.parseUnsigned(u32, q.key, 10) catch error.Invalid;
}
pub fn validate(q: Query) !void {
    if (try version(q) == 0 or q.operationId.len > 128 or q.prefix.len > 64 or q.limit > 100 or q.offset > 1000000) return error.Invalid;
    switch (q.op) {
        .createColumns => {
            try tables.validate(q.schemas);
            if (q.schemas != .object or q.schemas.object.count() != 1) return error.Invalid;
            const spec = q.schemas.object.get(q.entity) orelse return error.Invalid;
            if (spec.object.count() == 0) return error.Invalid;
            for (spec.object.values()) |kind| if (!eq(kind.string, "text") and !eq(kind.string, "int")) return error.Invalid;
        },
        .appendColumns => if (q.value != .array or q.value.array.items.len > 256) return error.Invalid,
        .scanColumns => if (q.value != .object) return error.Invalid,
        .sealColumns => {},
        else => return error.Invalid,
    }
}
fn eq(x: []const u8, y: []const u8) bool {
    return std.mem.eql(u8, x, y);
}
fn cell(field: db.Field, v: J, now: i64, default_field: []const u8) !db.Value {
    if (field.kind == .text and v == .string) return .{ .text = v.string };
    if (field.kind == .int and v == .integer) return .{ .int = v.integer };
    if (field.kind == .int and v == .null and eq(field.name, default_field)) return .{ .int = now };
    return error.Invalid;
}
fn append(a: A, table: *db.Table, fields: []const db.Field, meta: *Meta, rows: []const J, q: Query) !void {
    const batch = try a.alloc(db.Table.Input, rows.len);
    for (rows, batch, 0..) |row, *dest, i| {
        if (row != .array or row.array.items.len != fields.len) return error.Invalid;
        const values = try a.alloc(db.Value, fields.len);
        for (fields, values, row.array.items) |field, *val, v| val.* = try cell(field, v, q.now, q.prefix);
        dest.* = .{ .id = meta.count + i, .values = values };
    }
    try table.putBatch(batch);
    meta.count += batch.len;
    meta.affected = batch.len;
}

fn receiptKey(a: A, q: Query) ![]const u8 {
    return std.mem.concat(a, u8, &.{ "\x00once/", q.operationId });
}
fn digest(a: A, q: Query) !db.Hash {
    var hash: db.Hash = undefined;
    const signature = try std.json.Stringify.valueAlloc(a, .{ q.op, q.key, q.prefix, q.value }, .{});
    std.crypto.hash.sha2.Sha256.hash(signature, &hash, .{});
    return hash;
}

const LegacyPage = struct {
    alloc: A,
    docs: [][]const u8,
    len: usize = 0,
    fn visit(ctx: ?*anyopaque, _: db.Table.Route, _: u64, cells: []const db.Value) db.Error!bool {
        const self: *LegacyPage = @ptrCast(@alignCast(ctx.?));
        if (self.len >= self.docs.len or cells[0] != .text) return error.BadFormat;
        self.docs[self.len] = try self.alloc.dupe(u8, cells[0].text);
        self.len += 1;
        return true;
    }
};

// The migration declares the source slots for each legacy snapshot version.
// Only legacy snapshots use document decoding. Native reads never use readRows.
fn importLegacy(a: A, dir: db.KV, q: Query, table: *db.Table, fields: []const db.Field, meta: *Meta) !void {
    const header = try dir.get(a, "\x00dheader") orelse return;
    const old = try std.json.parseFromSliceLeaky(struct { version: u32, lengths: J }, a, header, .{ .ignore_unknown_fields = true });
    if (old.version >= meta.version) return error.Invalid;
    meta.previous = old.version;
    if (q.value != .object or old.lengths != .object) return error.Invalid;
    const plan = q.value.object.get(try std.fmt.allocPrint(a, "{d}", .{old.version})) orelse return error.Invalid;
    if (plan != .array) return error.Invalid;
    for (plan.array.items) |source| {
        if (source != .object) return error.Invalid;
        const name = source.object.get("table") orelse return error.Invalid;
        if (name != .string or !data.nameValid(name.string)) return error.Invalid;
        const length = old.lengths.object.get(name.string) orelse return error.Invalid;
        if (length != .integer or length.integer < 0) return error.Invalid;
        if (length.integer == 0) continue;
        const ref = try dir.get(a, try std.mem.concat(a, u8, &.{ "\x00t", name.string })) orelse return error.Invalid;
        if (ref.len != 32) return error.BadFormat;
        const prior = try db.Table.open(dir.store, ref[0..32].*);
        const boundary = source.object.get("boundary");
        if (boundary != null and length.integer != 1) return error.Invalid;
        var scratch = std.heap.ArenaAllocator.init(dir.store.allocator);
        defer scratch.deinit();
        var start: u64 = 0;
        while (start < length.integer) {
            defer _ = scratch.reset(.{ .retain_with_limit = 64 * 1024 });
            const temp = scratch.allocator();
            const end = @min(start + 128, @as(u64, @intCast(length.integer)));
            const docs = try temp.alloc([]const u8, @intCast(end - start));
            var copy = LegacyPage{ .alloc = temp, .docs = docs };
            _ = try prior.scan(.{ .ids = .{ .start = start, .end = end }, .select = &.{1} }, &copy, LegacyPage.visit);
            if (copy.len != docs.len) return error.Invalid;
            const batch = try temp.alloc(db.Table.Input, docs.len);
            for (docs, batch, 0..) |doc, *dest, i| {
                const row = try std.json.parseFromSliceLeaky(J, temp, doc, .{});
                if (row != .object) return error.Invalid;
                if (boundary) |key| {
                    if (key != .string) return error.Invalid;
                    const n = row.object.get(key.string) orelse return error.Invalid;
                    if (n != .integer or n.integer < 0 or n.integer > meta.count) return error.Invalid;
                    meta.sealed = @intCast(n.integer);
                } else {
                    const values = try temp.alloc(db.Value, fields.len);
                    for (values, fields) |*value, field| value.* = try cell(field, row.object.get(field.name) orelse return error.Invalid, 0, "");
                    dest.* = .{ .id = meta.count + i, .values = values };
                }
            }
            if (boundary == null) {
                try table.putBatch(batch);
                meta.count += batch.len;
            }
            start = end;
        }
        if (source.object.contains("seal")) meta.sealed = meta.count;
    }
}
pub fn apply(a: A, dir: *db.KV, q: Query, op: u64) !bool {
    const saved = try Meta.read(a, dir.*);
    var meta: Meta = undefined;
    if (q.op == .createColumns) {
        if (saved != null) return false;
        const fields = try fieldsFor(a, q);
        var table = try db.Table.create(dir.store, .{ .layout = .column, .partition_width = 128 }, fields);
        meta = .{ .snapshot = table.snapshot, .created = op, .version = try version(q) };
        try importLegacy(a, dir.*, q, &table, fields, &meta);
        meta.snapshot = table.snapshot;
    } else {
        meta = saved orelse return false;
        if (meta.version != try version(q)) return false;
        const key = try receiptKey(a, q);
        if (q.operationId.len > 0 and try dir.get(a, key) != null) return false;
        if (q.op == .sealColumns) {
            meta.affected = meta.count - meta.sealed;
            meta.sealed = meta.count;
        } else {
            var table = try db.Table.open(dir.store, meta.snapshot);
            const fields = try table.readFields(a);
            try append(a, &table, fields, &meta, q.value.array.items, q);
            meta.snapshot = table.snapshot;
        }
        if (q.operationId.len > 0) {
            var receipt: [40]u8 = undefined;
            receipt[0..32].* = try digest(a, q);
            std.mem.writeInt(u64, receipt[32..40], meta.affected, .little);
            // Publish the receipt and the new table reference in the same KV batch.
            try dir.putBatch(&.{
                .{ .key = key, .value = &receipt },
                .{ .key = meta_key, .value = try std.json.Stringify.valueAlloc(a, meta, .{}) },
            });
            return true;
        }
    }
    try dir.put(meta_key, try std.json.Stringify.valueAlloc(a, meta, .{}));
    return true;
}
pub fn result(a: A, dir: db.KV, q: Query, revision: ?u64, w: *W) !void {
    const meta = try Meta.read(a, dir) orelse return error.NotFound;
    if (meta.version != try version(q)) return error.Conflict;
    const table = try db.Table.open(dir.store, meta.snapshot);
    if (q.op == .createColumns) {
        const actual = try table.readFields(a);
        const expected = try fieldsFor(a, q);
        if (actual.len != expected.len) return error.Conflict;
        for (actual, expected) |x, y| if (!eq(x.name, y.name) or x.kind != y.kind) return error.Conflict;
        return std.json.Stringify.value(.{ .version = meta.version, .applied = if (meta.created == revision) meta.version -| meta.previous else 0 }, .{}, w);
    }
    if (q.op == .scanColumns) return scan(a, table, meta, q, w);
    var affected = meta.affected;
    if (q.operationId.len > 0) {
        const receipt = try dir.get(a, try receiptKey(a, q)) orelse return error.Conflict;
        if (receipt.len != 40 or !eq(receipt[0..32], &(try digest(a, q)))) return error.Conflict;
        affected = std.mem.readInt(u64, receipt[32..40], .little);
    }
    return w.print("{d}", .{affected});
}

const Rank = struct {
    sort: i64,
    id: u64,
    fn compare(_: void, x: Rank, y: Rank) std.math.Order {
        return if (x.sort == y.sort) std.math.order(y.id, x.id) else std.math.order(x.sort, y.sort);
    }
};
const Queue = std.PriorityQueue(Rank, void, Rank.compare);
const Rule = struct {
    slot: usize,
    op: []const u8,
    arg: J,
    fn match(r: Rule, v: db.Value) bool {
        if (eq(r.op, "in")) {
            for (r.arg.array.items) |x| {
                if (v == .text and x == .string and eq(v.text, x.string)) return true;
                if (v == .int and x == .integer and v.int == x.integer) return true;
            }
            return false;
        }
        if (v != .text or r.arg != .string) return false;
        if (eq(r.op, "startsWith")) return std.mem.startsWith(u8, v.text, r.arg.string);
        return std.mem.indexOf(u8, v.text, r.arg.string) != null;
    }
};
const Group = struct {
    name: []const u8,
    slot: usize,
    counts: std.StringHashMapUnmanaged(u64) = .empty,
    fn add(g: *Group, a: A, v: db.Value) db.Error!void {
        var buf: [32]u8 = undefined;
        const key = if (v == .int) std.fmt.bufPrint(&buf, "{d}", .{v.int}) catch unreachable else v.text;
        if (g.counts.getPtr(key)) |count| {
            count.* += 1;
            return;
        }
        if (g.counts.count() >= 2048) return error.BlockTooLarge;
        try g.counts.put(a, try a.dupe(u8, key), 1);
    }
};
const Cursor = struct {
    queue_allocator: A,
    alloc: A,
    fields: []const db.Field,
    selected: std.ArrayList(u32) = .empty,
    filters: std.ArrayList(db.Table.Predicate) = .empty,
    extra: std.ArrayList(Rule) = .empty,
    groups: std.ArrayList(Group) = .empty,
    order: usize = 0,
    queue: Queue = .empty,
    keep: usize = 0,
    count: u64 = 0,
    fn project(c: *Cursor, field: db.Field) !usize {
        for (c.selected.items, 0..) |f, i| if (f == field.id) return i;
        try c.selected.append(c.alloc, field.id);
        return c.selected.items.len - 1;
    }
    fn find(c: *Cursor, name: J) !db.Field {
        if (name != .string) return error.Invalid;
        for (c.fields) |f| if (eq(f.name, name.string)) return f;
        return error.Invalid;
    }
    fn bind(c: *Cursor, rule: J) !void {
        if (rule != .array or rule.array.items.len != 3) return error.Invalid;
        const args = rule.array.items;
        const field = try c.find(args[0]);
        if (args[1] != .string) return error.Invalid;
        const op = args[1].string;
        const v = args[2];
        if (eq(op, "contains") or eq(op, "startsWith") or eq(op, "in")) {
            if (eq(op, "in")) {
                if (v != .array) return error.Invalid;
            } else if (field.kind != .text or v != .string) return error.Invalid;
            try c.extra.append(c.alloc, .{ .slot = try c.project(field), .op = op, .arg = v });
            return;
        }
        const cmp: db.Table.Predicate.Op = if (eq(op, "eq")) .eq else if (eq(op, "gt")) .gt else if (eq(op, "gte")) .ge else if (eq(op, "lt")) .lt else if (eq(op, "lte")) .le else return error.Invalid;
        try c.filters.append(c.alloc, .{ .field = field.id, .op = cmp, .operand = try cell(field, v, 0, "") });
    }
    fn visit(ctx: ?*anyopaque, _: db.Table.Route, id: u64, values: []const db.Value) db.Error!bool {
        const c: *Cursor = @ptrCast(@alignCast(ctx.?));
        for (c.extra.items) |r| if (!r.match(values[r.slot])) return true;
        c.count += 1;
        for (c.groups.items) |*g| try g.add(c.alloc, values[g.slot]);
        if (c.keep != 0) {
            const rank = Rank{ .sort = values[c.order].int, .id = id };
            if (c.queue.count() == c.keep) {
                if (Rank.compare({}, rank, c.queue.peek().?) != .gt) return true;
                _ = c.queue.pop();
            }
            try c.queue.push(c.queue_allocator, rank);
        }
        return true;
    }
};
const Output = struct {
    fields: []const db.Field,
    w: *W,
    fn visit(ctx: ?*anyopaque, _: db.Table.Route, _: u64, values: []const db.Value) db.Error!bool {
        const out: *Output = @ptrCast(@alignCast(ctx.?));
        const w = out.w;
        w.writeByte('{') catch return error.BlockTooLarge;
        for (out.fields, values, 0..) |f, v, i| {
            if (i != 0) w.writeByte(',') catch return error.BlockTooLarge;
            w.print("\"{s}\":", .{f.name}) catch return error.BlockTooLarge;
            switch (v) {
                .int => |n| w.print("{d}", .{n}) catch return error.BlockTooLarge,
                .text => |s| std.json.Stringify.value(s, .{}, w) catch return error.BlockTooLarge,
                else => return error.BadFormat,
            }
        }
        w.writeByte('}') catch return error.BlockTooLarge;
        return false;
    }
};
fn scan(a: A, table: db.Table, meta: Meta, q: Query, w: *W) !void {
    const fields = try table.readFields(a);
    const req = q.value.object;
    var c = Cursor{ .queue_allocator = table.store.allocator, .alloc = a, .fields = fields };
    const ids: db.Table.Range = if (eq(q.prefix, "sealed")) .{ .end = meta.sealed } else if (eq(q.prefix, "active")) .{ .start = meta.sealed } else .{};
    if (req.get("rules")) |rules| {
        if (rules != .array) return error.Invalid;
        for (rules.array.items) |rule| try c.bind(rule);
    }
    if (req.get("groups")) |groups| {
        if (groups != .array) return error.Invalid;
        for (groups.array.items) |name| {
            const f = try c.find(name);
            try c.groups.append(a, .{ .slot = try c.project(f), .name = f.name });
        }
    }
    const available = (ids.end orelse meta.count) - (ids.start orelse 0);
    if (q.limit > 0 and q.offset < available) {
        const f = try c.find(req.get("desc") orelse return error.Invalid);
        if (f.kind != .int) return error.Invalid;
        c.order = try c.project(f);
        c.keep = @min(available, q.offset + q.limit);
    }
    // Ranking memory scales with the requested window, outside the VM.
    try c.queue.ensureTotalCapacityPrecise(table.store.allocator, c.keep);
    defer c.queue.deinit(table.store.allocator);
    if (c.keep == 0 and c.groups.items.len == 0 and c.filters.items.len == 0 and c.extra.items.len == 0) {
        c.count = available;
    } else {
        _ = try table.scan(.{ .ids = ids, .where = c.filters.items, .select = c.selected.items }, &c, Cursor.visit);
    }
    try w.print("{{\"totalCount\":{d},\"count\":{d},\"sealed\":{d},\"groups\":{{", .{ c.count, meta.count, meta.sealed });
    for (c.groups.items, 0..) |g, i| {
        if (i != 0) try w.writeByte(',');
        try w.print("\"{s}\":{{", .{g.name});
        var it = g.counts.iterator();
        var first = true;
        while (it.next()) |entry| {
            if (!first) try w.writeByte(',');
            first = false;
            try std.json.Stringify.value(entry.key_ptr.*, .{}, w);
            try w.print(":{d}", .{entry.value_ptr.*});
        }
        try w.writeByte('}');
    }
    try w.writeAll("},\"items\":[");
    const page = try a.alloc(u64, c.queue.count() -| q.offset);
    for (0..page.len) |i| page[page.len - 1 - i] = c.queue.pop().?.id;
    var out = Output{ .fields = fields, .w = w };
    for (page, 0..) |id, i| {
        if (i != 0) try w.writeByte(',');
        _ = try table.scan(.{ .ids = .{ .start = id, .end = id + 1 } }, &out, Output.visit);
    }
    try w.writeAll("]}");
}
