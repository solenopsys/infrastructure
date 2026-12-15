const records = @import("records.zig");
const std = @import("std");
const IndexedTable = @import("../table/indexed.zig").IndexedTable;
const indexing = @import("../table/index.zig");
const schema = @import("../entities/schema.zig");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const Table = @import("../table/table.zig").Table;
const KV = @import("../kv/kv.zig").KV;
const Error = @import("../errors.zig").Error;

pub const Query = struct {
    kind: enum { inner, left, semi, anti } = .inner,
    left: IndexedTable.Query = .{},
    left_fields: []const u32,
    /// Empty string selects the right primary index.
    right_index: []const u8 = "",
    /// Applied before deciding if the left row has any matches.
    right_where: []const records.Predicate = &.{},
    right_select: ?[]const u32 = null,
    offset: usize = 0,
    limit: ?usize = null,
};

pub const Stats = struct {
    left: IndexedTable.ScanStats = .{},
    probes: usize = 0,
    right_rows: usize = 0,
    returned: usize = 0,
};

pub const Visitor = *const fn (?*anyopaque, u64, []const schema.Value, ?u64, ?[]const schema.Value) Error!bool;

/// An indexed equality join on all or a leading prefix of the right index.
/// A null join key is unmatched. A partial index cannot represent all right rows.
pub fn run(left: IndexedTable, right: IndexedTable, query: Query, context: ?*anyopaque, visitor: Visitor) Error!Stats {
    return exchange(left, right, query, context, visitor, left.store.allocator, 0);
}

pub fn exchange(left: IndexedTable, right: IndexedTable, query: Query, context: ?*anyopaque, visitor: Visitor, alloc: std.mem.Allocator, shards: usize) Error!Stats {
    if (query.left_fields.len == 0 or query.left.distinct or query.left.total_count) return error.InvalidQuery;
    if (query.limit == 0) return .{};
    var right_file = right.store.fileSession();
    defer if (right_file) |*file| file.deinit();
    const read = if (right_file) |*file| file else right.store;
    var left_file = left.store.fileSession();
    defer if (left_file) |*file| file.deinit();
    const left_read = if (left_file) |*file| file else left.store;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const temp = arena.allocator();
    const left_state = try left.load(left_read, temp);
    const right_state = try right.load(read, temp);
    const left_layout = try schema.load(left_read, temp, left_state.rows.state.definition);
    const right_layout = try schema.load(read, temp, right_state.rows.state.definition);
    const index = for (right_state.indexes) |idx| {
        if (std.mem.eql(u8, idx.definition.name, query.right_index)) break idx;
    } else return error.MissingEntity;
    if (index.definition.where_not_null.len != 0 or query.left_fields.len > index.definition.columns.len) return error.InvalidQuery;
    const left_projected = try schema.selectFields(temp, left_layout, query.left.select);
    const fields = try temp.alloc(u32, left_projected.len + query.left_fields.len);
    for (fields[0..left_projected.len], left_projected) |*field, pos| field.* = left_layout.fields[pos].id;
    @memcpy(fields[left_projected.len..], query.left_fields);
    for (query.left_fields, index.definition.columns[0..query.left_fields.len]) |field, col| {
        const from = left_layout.fields[left_layout.find(field) orelse return error.UnknownField];
        const to = right_layout.fields[right_layout.find(col.field).?];
        if (col.json_path.len == 0 and from.kind != to.kind) return error.InvalidQuery;
    }
    const right_projected = try schema.selectFields(temp, right_layout, query.right_select);
    if (shards != 0) {
        const cols = index.definition.columns[0..query.left_fields.len];
        const right_fields = try temp.alloc(u32, right_projected.len + cols.len);
        for (right_fields[0..right_projected.len], right_projected) |*f, pos| f.* = right_layout.fields[pos].id;
        for (right_fields[right_projected.len..], cols) |*f, c| {
            if (c.json_path.len != 0) return error.InvalidQuery;
            f.* = c.field;
        }
        var x = Exchange{ .buckets = try temp.alloc(Exchange.Bucket, shards), .temp = temp, .definition = index.definition, .left_len = left_projected.len, .right_len = right_projected.len, .query = query, .ctx = context, .visitor = visitor };
        @memset(x.buckets, .empty);
        _ = try right.scan(.{ .where = query.right_where, .select = right_fields }, &x, Exchange.build);
        var l = query.left;
        l.select = fields;
        x.stats.left = try left.scan(l, &x, Exchange.probe);
        return x.stats;
    }
    var binder: records.Binder = .{ .temp = temp, .layout = right_layout };
    const filters = try binder.bindPredicates(query.right_where);
    const selected = try temp.alloc(usize, right_projected.len + binder.fields.items.len);
    @memcpy(selected[0..right_projected.len], right_projected);
    for (selected[right_projected.len..], binder.fields.items) |*pos, field| pos.* = right_layout.find(field).?;
    var scratch = std.heap.ArenaAllocator.init(read.allocator);
    defer scratch.deinit();
    var join: Join = .{
        .query = query,
        .points = .init(right_state.rows, read, right_layout),
        .index = try KV.open(right.store, index.root),
        .definition = index.definition,
        .storage = read,
        .scratch = &scratch,
        .left_len = left_projected.len,
        .right_selected = selected,
        .right_len = right_projected.len,
        .filters = filters,
        .right_values = try temp.alloc(schema.Value, selected.len),
        .context = context,
        .visitor = visitor,
    };
    defer join.points.deinit();
    var request = query.left;
    request.select = fields;
    join.stats.left = try left.scan(request, &join, Join.visitLeft);
    return join.stats;
}

const Join = struct {
    query: Query,
    points: Table.PointReader,
    index: KV,
    definition: indexing.Definition,
    storage: *blocks.Store,
    scratch: *std.heap.ArenaAllocator,
    left_len: usize,
    right_len: usize,
    filters: []const records.BoundPredicate,
    right_selected: []const usize,
    right_values: []schema.Value,
    context: ?*anyopaque,
    visitor: Visitor,
    stats: Stats = .{},
    left_id: u64 = undefined,
    left_values: []const schema.Value = undefined,
    matched_left: bool = false,
    stopped: bool = false,
    skipped: usize = 0,

    fn visitLeft(ptr: ?*anyopaque, _: Table.Route, id: u64, values: []const schema.Value) Error!bool {
        const self: *Join = @ptrCast(@alignCast(ptr.?));
        self.left_id = id;
        self.left_values = values[0..self.left_len];
        self.matched_left = false;
        const key = values[self.left_len..];
        for (key) |value| {
            if (value == .null_value) break;
        } else {
            const allocator = self.storage.allocator;
            const prefix = try self.definition.prefix(allocator, key);
            defer allocator.free(prefix);
            self.stats.probes += 1;
            _ = try self.index.scan(.{ .keys = .{ .prefix = prefix } }, self, visitRight);
        }
        if (!self.matched_left and (self.query.kind == .left or self.query.kind == .anti)) {
            return self.emit(null, null);
        }
        if (self.matched_left and self.query.kind == .semi) return self.emit(null, null);
        return !self.stopped;
    }

    fn visitRight(ptr: ?*anyopaque, _: KV.Route, _: []const u8, value: []const u8) Error!bool {
        const self: *Join = @ptrCast(@alignCast(ptr.?));
        const exists_only = self.query.kind == .semi or self.query.kind == .anti;
        if (value.len != 8) return error.BadFormat;
        const id = try format.read(u64, value);
        defer _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        if (!exists_only or self.filters.len > 0) {
            const temp = self.scratch.allocator();
            if (!try self.points.read(temp, id, self.right_selected, self.right_values)) return error.BadFormat;
            for (self.filters) |filter| {
                if (!try records.matchesCell(temp, filter.condition, self.right_values[self.right_len + filter.position])) return true;
            }
        }
        self.matched_left = true;
        self.stats.right_rows += 1;
        if (exists_only) return false;
        return self.emit(id, self.right_values[0..self.right_len]);
    }

    fn emit(self: *Join, id: ?u64, values: ?[]const schema.Value) Error!bool {
        if (self.skipped < self.query.offset) {
            self.skipped += 1;
            return true;
        }
        self.stats.returned += 1;
        const more = try self.visitor(self.context, self.left_id, self.left_values, id, values);
        self.stopped = !more or self.stats.returned == self.query.limit;
        return !self.stopped;
    }
};

test "unmatched left row is paged once, and limit stops further probes" {
    const t = std.testing;
    const Sink = struct {
        fn visit(_: ?*anyopaque, id: u64, left: []const schema.Value, rid: ?u64, right: ?[]const schema.Value) Error!bool {
            if (id != 4 or left.len != 0 or rid != null or right != null) return error.BadFormat;
            return true;
        }
    };
    var state: Join = undefined;
    state.query = .{ .left_fields = &.{1}, .kind = .left, .offset = 1, .limit = 1 };
    state.stats = .{};
    state.skipped = 0;
    state.left_id = 4;
    state.left_values = &.{};
    state.context = null;
    state.visitor = Sink.visit;
    try t.expect(try state.emit(null, null));
    try t.expect(!try state.emit(null, null));
    try t.expectEqual(1, state.stats.returned);
    try t.expect(state.stopped);
}

const Exchange = struct {
    const Row = struct { id: u64, cells: []schema.Value };
    const Bucket = std.StringHashMapUnmanaged(std.ArrayList(Row));
    buckets: []Bucket,
    temp: std.mem.Allocator,
    definition: indexing.Definition,
    left_len: usize,
    right_len: usize,
    query: Query,
    ctx: ?*anyopaque,
    visitor: Visitor,
    stats: Stats = .{},
    skip: usize = 0,

    fn bucket(self: *Exchange, key: []const u8) *Bucket {
        return &self.buckets[std.hash.Wyhash.hash(0, key) % self.buckets.len];
    }
    fn build(ptr: ?*anyopaque, _: Table.Route, id: u64, cells: []const schema.Value) Error!bool {
        const self: *Exchange = @ptrCast(@alignCast(ptr.?));
        const keys = cells[self.right_len..];
        for (keys) |k| if (k == .null_value) return true;
        const key = try self.definition.prefix(self.temp, keys);
        const entry = try self.bucket(key).getOrPut(self.temp, key);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        const copy = try self.temp.alloc(schema.Value, self.right_len);
        for (copy, cells[0..self.right_len]) |*v, c| v.* = try schema.copyValue(self.temp, c);
        try entry.value_ptr.append(self.temp, .{ .id = id, .cells = copy });
        self.stats.right_rows += 1;
        return true;
    }
    fn probe(ptr: ?*anyopaque, _: Table.Route, id: u64, cells: []const schema.Value) Error!bool {
        const self: *Exchange = @ptrCast(@alignCast(ptr.?));
        const left = cells[0..self.left_len];
        const keys = cells[self.left_len..];
        for (keys) |k| {
            if (k == .null_value) break;
        } else {
            const key = try self.definition.prefix(self.temp, keys);
            self.stats.probes += 1;
            if (self.bucket(key).get(key)) |matches| {
                if (self.query.kind == .anti) return true;
                if (self.query.kind == .semi) return self.emit(id, left, null, null);
                for (matches.items) |row| if (!try self.emit(id, left, row.id, row.cells)) return false;
                return true;
            }
        }
        if (self.query.kind == .left or self.query.kind == .anti) return self.emit(id, left, null, null);
        return true;
    }
    fn emit(self: *Exchange, id: u64, left: []const schema.Value, rid: ?u64, right: ?[]const schema.Value) Error!bool {
        if (self.skip < self.query.offset) {
            self.skip += 1;
            return true;
        }
        self.stats.returned += 1;
        return try self.visitor(self.ctx, id, left, rid, right) and self.stats.returned != self.query.limit;
    }
};
