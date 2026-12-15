const std = @import("std");
const schema = @import("../entities/schema.zig");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const Table = @import("../table/table.zig").Table;
const indexed = @import("../table/indexed.zig");
const indexing = @import("../table/index.zig");
const tuple = @import("../storage/tuple.zig");
const KV = @import("../kv/kv.zig").KV;
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;
const Value = schema.Value;

pub const Predicate = struct {
    field: u32,
    op: Op,
    value: Value = .null_value,
    values: []const Value = &.{},
    collation: indexing.Collation = .binary,
    json_path: []const u8 = "",

    pub const Op = enum { eq, ne, lt, le, gt, ge, is_null, is_not_null, in, not_in, like, not_like, prefix };

    pub fn column(self: Predicate) indexing.Column {
        return .{ .field = self.field, .collation = self.collation, .json_path = self.json_path };
    }
};

/// Boolean expression over predicates. Null checks are explicit. NOT negates
/// the boolean result, including a failed comparison against an absent field.
pub const Filter = union(enum) {
    predicate: Predicate,
    all: []const Filter,
    any: []const Filter,
    negate: *const Filter,
};

pub fn validateFilter(binder: *Binder, filter: Filter) Error!void {
    _ = try Condition.bind(binder, filter, 0);
}

const Condition = union(enum) {
    predicate: BoundPredicate,
    all: []const Condition,
    any: []const Condition,
    negate: *const Condition,

    fn bind(binder: *Binder, node: Filter, depth: usize) Error!Condition {
        if (depth == 64) return error.InvalidQuery;
        switch (node) {
            .predicate => |p| return .{ .predicate = (try binder.bindPredicates(&.{p}))[0] },
            .negate => |child| {
                const result = try binder.temp.create(Condition);
                result.* = try bind(binder, child.*, depth + 1);
                return .{ .negate = result };
            },
            .all, .any => {
                const children = if (node == .all) node.all else node.any;
                const result = try binder.temp.alloc(Condition, children.len);
                for (children, result) |child, *out| out.* = try bind(binder, child, depth + 1);
                return if (node == .all) .{ .all = result } else .{ .any = result };
            },
        }
    }
    fn evaluate(self: Condition, temp: Allocator, row: []const Value) Error!bool {
        switch (self) {
            .predicate => |b| return matchesCell(temp, b.condition, row[b.position]),
            .negate => |child| return !try child.evaluate(temp, row),
            .all => |children| {
                for (children) |child| if (!try child.evaluate(temp, row)) return false;
                return true;
            },
            .any => |children| {
                for (children) |child| if (try child.evaluate(temp, row)) return true;
                return false;
            },
        }
    }
};

test "nested conditions short circuit and recursive object graphs are bounded" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var binder = Binder{ .temp = arena.allocator(), .layout = .{ .fields = &.{}, .offsets = &.{}, .row_header = 0, .previous = null } };
    var loop: Filter = undefined;
    loop = .{ .negate = &loop };
    try t.expectError(error.InvalidQuery, Condition.bind(&binder, loop, 0));
    const truth = Condition{ .all = &.{} };
    const invalid = Condition{ .predicate = .{ .position = 0, .condition = .{ .field = 1, .op = .is_null } } };
    try t.expect(try (Condition{ .any = &.{ truth, invalid } }).evaluate(t.allocator, &.{}));
}

pub const Query = struct {
    filter: ?Filter = null,
    ids: Table.Range = .{},
    where: []const Predicate = &.{},
    /// At least one listed conjunction must match, in addition to where.
    any_of: []const []const Predicate = &.{},
    select: ?[]const u32 = null,
    order_by: []const indexing.Column = &.{},
    offset: usize = 0,
    limit: ?usize = null,
    total_count: bool = false,
    distinct: bool = false,
};

pub const Stats = struct {
    workers: usize = 0,
    used_index: bool = false,
    index_partitions: usize = 0,
    table_partitions: usize = 0,
    groups_pruned: usize = 0,
    index_entries: usize = 0,
    rows_examined: usize = 0,
    rows_returned: usize = 0,
    /// Complete when total_count was requested, or the scan ran to completion.
    matched: usize = 0,
    sort_buffer_peak: usize = 0,
};

pub const Binder = struct {
    temp: Allocator,
    layout: schema.Layout,
    fields: std.ArrayList(u32) = .empty,
    positions: std.AutoHashMapUnmanaged(u32, usize) = .empty,

    fn bind(self: *Binder, field: u32) Error!usize {
        if (self.layout.find(field) == null) return error.UnknownField;
        const result = try self.positions.getOrPut(self.temp, field);
        if (!result.found_existing) {
            result.value_ptr.* = self.fields.items.len;
            try self.fields.append(self.temp, field);
        }
        return result.value_ptr.*;
    }

    fn bindColumn(self: *Binder, col: indexing.Column) Error!usize {
        const pos = try self.bind(col.field);
        const field = self.layout.fields[self.layout.find(col.field).?];
        if ((col.json_path.len != 0 or col.collation != .binary) and field.kind != .text) return error.InvalidQuery;
        return pos;
    }

    pub fn bindPredicates(self: *Binder, conditions: []const Predicate) Error![]BoundPredicate {
        const filters = try self.temp.alloc(BoundPredicate, conditions.len);
        for (filters, conditions) |*out, condition| {
            const pos = try self.bindColumn(condition.column());
            const field = self.layout.fields[self.layout.find(condition.field).?];
            switch (condition.op) {
                .in, .not_in => for (condition.values) |value| {
                    if (condition.json_path.len == 0 and value != .null_value and !field.accepts(value)) return error.InvalidQuery;
                },
                .is_null, .is_not_null => {},
                .like, .not_like, .prefix => if (condition.value != .text or (condition.json_path.len == 0 and field.kind != .text)) return error.InvalidQuery,
                else => if (condition.value == .null_value or (condition.json_path.len == 0 and !field.accepts(condition.value))) return error.InvalidQuery,
            }
            out.* = .{ .condition = condition, .position = pos };
        }
        return filters;
    }
};

pub const BoundPredicate = struct { condition: Predicate, position: usize };
const BoundOrder = struct { column: indexing.Column, position: usize };

const Plan = struct {
    idx: indexing.Index,
    ranges: []const KV.Range,
    ordered: bool,
    reverse: bool,
    score: usize,
};

fn sameColumn(left: indexing.Column, right: indexing.Column) bool {
    return left.field == right.field and left.collation == right.collation and std.mem.eql(u8, left.json_path, right.json_path);
}

fn canUsePartial(idx: indexing.Index, where: []const Predicate) bool {
    for (idx.definition.where_not_null) |field| {
        for (where) |predicate| {
            if (predicate.field == field and predicate.op != .is_null) break;
        } else return false;
    }
    return true;
}

fn orderedBy(columns: []const indexing.Column, order: []const indexing.Column, reverse: bool) bool {
    if (order.len > columns.len) return false;
    for (order, columns[0..order.len]) |requested, available| {
        if (!sameColumn(requested, available) or (requested.direction == available.direction) == reverse) return false;
    }
    return true;
}

fn nextPrefix(temp: Allocator, key: []const u8) Error!?[]const u8 {
    var length = key.len;
    while (length != 0) : (length -= 1) {
        if (key[length - 1] != 255) {
            const out = try temp.dupe(u8, key[0..length]);
            out[length - 1] += 1;
            return out;
        }
    }
    return null;
}

fn boundKey(temp: Allocator, prefix: []const u8, col: indexing.Column, value: Value) Error![]const u8 {
    var bytes: format.Bytes = .empty;
    try bytes.appendSlice(temp, prefix);
    try col.append(temp, &bytes, value);
    return bytes.items;
}

fn indexPlan(temp: Allocator, idx: indexing.Index, request: Query) Error!?Plan {
    if (!canUsePartial(idx, request.where)) return null;
    const cols = idx.definition.columns;
    var prefix: format.Bytes = .empty;
    var matched: usize = 0;
    for (cols) |col| {
        for (request.where) |predicate| {
            if (!sameColumn(col, predicate.column())) continue;
            if (predicate.op == .eq or predicate.op == .is_null or
                (predicate.op == .in and predicate.values.len == 1 and predicate.values[0] != .null_value))
            {
                const value = switch (predicate.op) {
                    .is_null => .null_value,
                    .in => predicate.values[0],
                    else => predicate.value,
                };
                try col.append(temp, &prefix, value);
                matched += 1;
                break;
            }
        } else break;
    }

    var ranges: std.ArrayList(KV.Range) = .empty;
    var has_range = false;
    var multiple = false;
    if (matched < cols.len) {
        for (request.where) |predicate| {
            if (predicate.op != .in or !sameColumn(cols[matched], predicate.column())) continue;
            multiple = true;
            const keys = try temp.alloc([]const u8, predicate.values.len);
            var length: usize = 0;
            for (predicate.values) |value| {
                if (value == .null_value) continue;
                keys[length] = try boundKey(temp, prefix.items, cols[matched], value);
                length += 1;
            }
            std.mem.sortUnstable([]const u8, keys[0..length], {}, keyLess);
            for (keys[0..length], 0..) |key, i| {
                if (i != 0 and std.mem.eql(u8, keys[i - 1], key)) continue;
                try ranges.append(temp, try indexRange(temp, cols[matched + 1 ..], key, request.where, &has_range));
            }
            break;
        }
    }
    if (!multiple) try ranges.append(temp, try indexRange(temp, cols[matched..], prefix.items, request.where, &has_range));

    const forward = orderedBy(cols[matched..], request.order_by, false) or orderedBy(cols, request.order_by, false);
    const reverse = !forward and (orderedBy(cols[matched..], request.order_by, true) or orderedBy(cols, request.order_by, true));
    const ordered = forward or reverse;
    if (matched == 0 and !multiple and !has_range and (request.order_by.len == 0 or !ordered)) return null;
    return .{
        .idx = idx,
        .ranges = ranges.items,
        .ordered = ordered,
        .reverse = reverse,
        .score = matched * 4 + @as(usize, @intFromBool(has_range or multiple)) * 2 + @intFromBool(ordered),
    };
}

fn keyLess(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn indexRange(temp: Allocator, columns: []const indexing.Column, prefix: []const u8, where: []const Predicate, bounded: *bool) Error!KV.Range {
    var range: KV.Range = .{
        .start = if (prefix.len == 0) null else prefix,
        .end = try nextPrefix(temp, prefix),
    };
    if (columns.len == 0) return range;
    const col = columns[0];
    for (where) |predicate| {
        if (!sameColumn(col, predicate.column())) continue;
        const op: Predicate.Op = if (col.direction == .asc) predicate.op else switch (predicate.op) {
            .lt => .gt,
            .le => .ge,
            .gt => .lt,
            .ge => .le,
            else => predicate.op,
        };
        switch (op) {
            .gt, .ge => {
                const key = try boundKey(temp, prefix, col, predicate.value);
                const start = if (op == .gt) (try nextPrefix(temp, key)) orelse {
                    return .{ .start = "", .end = "" };
                } else key;
                tightenStart(&range, start);
            },
            .lt, .le => {
                const key = try boundKey(temp, prefix, col, predicate.value);
                if (if (op == .le) try nextPrefix(temp, key) else key) |end| tightenEnd(&range, end);
            },
            .prefix => {
                const key = try boundKey(temp, prefix, col, predicate.value);
                const start = key[0 .. key.len - 2];
                tightenStart(&range, start);
                if (try nextPrefix(temp, start)) |end| tightenEnd(&range, end);
            },
            else => continue,
        }
        bounded.* = true;
    }
    return range;
}

fn tightenStart(range: *KV.Range, start: []const u8) void {
    if (range.start == null or std.mem.order(u8, start, range.start.?) == .gt) range.start = start;
}

fn tightenEnd(range: *KV.Range, end: []const u8) void {
    if (range.end == null or std.mem.order(u8, end, range.end.?) == .lt) range.end = end;
}

pub fn scan(table: indexed.IndexedTable, request: Query, context: ?*anyopaque, visitor: Table.Visitor) Error!Stats {
    return scanJob(table, request, context, visitor, null);
}

pub fn scanJob(table: indexed.IndexedTable, request: Query, context: ?*anyopaque, visitor: Table.Visitor, job: ?@import("shards.zig").Job) Error!Stats {
    var file = table.store.fileSession();
    defer if (file) |*session| session.deinit();
    const storage = if (file) |*session| session else table.store;
    var arena = std.heap.ArenaAllocator.init(storage.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const state = try table.load(storage, temp);
    const layout = try schema.load(storage, temp, state.rows.state.definition);
    var binder: Binder = .{ .temp = temp, .layout = layout };
    const selected = try schema.selectFields(temp, layout, request.select);
    const projection = try temp.alloc(usize, selected.len);
    for (selected, projection) |pos, *target| target.* = try binder.bind(layout.fields[pos].id);
    const filter = if (request.filter) |node| try Condition.bind(&binder, node, 0) else null;
    const all = try binder.bindPredicates(request.where);
    const any = try temp.alloc([]BoundPredicate, request.any_of.len);
    for (any, request.any_of) |*out, conditions| out.* = try binder.bindPredicates(conditions);
    const order = try temp.alloc(BoundOrder, request.order_by.len);
    for (order, request.order_by) |*out, col| out.* = .{ .column = col, .position = try binder.bindColumn(col) };

    var plan: ?Plan = null;
    for (state.indexes) |idx| {
        if (job != null) break;
        const candidate = (try indexPlan(temp, idx, request)) orelse continue;
        if (plan == null or candidate.score > plan.?.score) plan = candidate;
    }

    if (request.limit == 0 and !request.total_count) return .{};
    var row_scratch = std.heap.ArenaAllocator.init(storage.allocator);
    defer row_scratch.deinit();
    const used = try schema.selectFields(temp, layout, binder.fields.items);
    var cursor: Cursor = .{
        .table = state.rows,
        .storage = storage,
        .points = Table.PointReader.init(state.rows, storage, layout),
        .temp = temp,
        .scratch = &row_scratch,
        .request = request,
        .filter = filter,
        .all = all,
        .any = any,
        .sort = request.order_by.len != 0 and (plan == null or !plan.?.ordered),
        .order = order,
        .used = used,
        .projection = projection,
        .row = try temp.alloc(Value, used.len),
        .projected = try temp.alloc(Value, projection.len),
        .context = context,
        .visitor = visitor,
    };
    defer cursor.deinit();
    if (plan) |strategy| {
        const kv = try KV.open(table.store, strategy.idx.root);
        cursor.stats.used_index = true;
        for (0..strategy.ranges.len) |offset| {
            if (!request.total_count and !cursor.sort and (cursor.stopped or cursor.stats.rows_returned == request.limit)) break;
            const pos = if (strategy.reverse) strategy.ranges.len - 1 - offset else offset;
            var range = strategy.ranges[pos];
            range.reverse = strategy.reverse;
            const result = try kv.scan(.{ .keys = .{ .range = range } }, &cursor, Cursor.indexRow);
            cursor.stats.index_partitions += result.partitions;
        }
        cursor.stats.table_partitions = cursor.visited.count();
    } else {
        // Only push conjunctions with identical comparison semantics.
        var pushed: std.ArrayList(Table.Predicate) = .empty;
        if (state.rows.state.layout == .column) for (request.where) |p| {
            if (p.json_path.len != 0 or (p.value != .int and p.value != .uint)) continue;
            const op: Table.Predicate.Op = switch (p.op) {
                .eq => .eq,
                .ne => .ne,
                .lt => .lt,
                .le => .le,
                .gt => .gt,
                .ge => .ge,
                else => continue,
            };
            try pushed.append(temp, .{ .field = p.field, .operand = p.value, .op = op });
        };
        const result = try @import("scan.zig").scanJob(state.rows.store, state.rows.state, .{ .ids = request.ids, .select = binder.fields.items, .where = pushed.items }, &cursor, Cursor.visitRow, job);
        cursor.stats.groups_pruned = result.groups_pruned;
        cursor.stats.table_partitions = result.partitions;
    }
    if (cursor.sort) try cursor.finishSorted();
    return cursor.stats;
}

const Candidate = struct { id: u64, route: Table.Route, key: []const u8, values: []const Value };
const Candidates = std.PriorityQueue(Candidate, void, candidatePriority);

fn compareCandidate(a: Candidate, b: Candidate) std.math.Order {
    const key = std.mem.order(u8, a.key, b.key);
    return if (key == .eq) std.math.order(a.id, b.id) else key;
}

fn candidatePriority(_: void, a: Candidate, b: Candidate) std.math.Order {
    return compareCandidate(b, a);
}

fn freeCandidate(allocator: Allocator, candidate: Candidate) void {
    allocator.free(candidate.key);
    freeValues(allocator, candidate.values);
}

pub fn freeValues(allocator: Allocator, values: []const Value) void {
    for (values) |value| releaseValue(allocator, value);
    allocator.free(values);
}

fn releaseValue(allocator: Allocator, value: Value) void {
    switch (value) {
        .text => |bytes| allocator.free(bytes),
        .bytes => |bytes| allocator.free(bytes),
        else => {},
    }
}

const Cursor = struct {
    table: Table,
    storage: *blocks.Store,
    points: Table.PointReader,
    temp: Allocator,
    scratch: *std.heap.ArenaAllocator,
    request: Query,
    filter: ?Condition,
    all: []const BoundPredicate,
    any: []const []BoundPredicate,
    sort: bool,
    order: []const BoundOrder,
    used: []const usize,
    projection: []const usize,
    row: []Value,
    projected: []Value,
    context: ?*anyopaque,
    visitor: Table.Visitor,
    stats: Stats = .{},
    visited: std.AutoHashMapUnmanaged(u64, void) = .empty,
    candidates: Candidates = .initContext({}),
    distinct_keys: std.StringHashMapUnmanaged(void) = .empty,
    stopped: bool = false,

    fn deinit(self: *Cursor) void {
        self.points.deinit();
        for (self.candidates.items) |candidate| freeCandidate(self.storage.allocator, candidate);
        self.candidates.deinit(self.storage.allocator);
    }

    fn indexRow(raw: ?*anyopaque, _: Table.Route, _: []const u8, value: []const u8) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(raw.?));
        if (value.len != 8) return error.BadFormat;
        const id = try format.read(u64, value);
        self.stats.index_entries += 1;
        if (id < (self.request.ids.start orelse 0) or (self.request.ids.end != null and id >= self.request.ids.end.?)) return true;
        const route = self.table.route(id);
        try self.visited.put(self.temp, route.partition, {});
        if (!try self.points.read(self.scratch.allocator(), id, self.used, self.row)) return error.BadFormat;
        return visitRow(self, route, id, self.row);
    }

    fn visitRow(raw: ?*anyopaque, route: Table.Route, id: u64, row: []const Value) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(raw.?));
        defer _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        const temp = self.scratch.allocator();
        self.stats.rows_examined += 1;
        if (!try matchesAll(temp, self.all, row)) return true;
        if (self.filter) |condition| if (!try condition.evaluate(temp, row)) return true;
        if (self.any.len != 0) {
            for (self.any) |group| {
                if (try matchesAll(temp, group, row)) break;
            } else return true;
        }
        if (self.request.distinct) {
            var key: format.Bytes = .empty;
            for (self.projection) |pos| try tuple.appendPart(&key, temp, formatPart(row[pos]), false);
            const entry = try self.distinct_keys.getOrPut(self.temp, key.items);
            if (entry.found_existing) return true;
            entry.key_ptr.* = try self.temp.dupe(u8, key.items);
        }
        self.stats.matched += 1;
        if (self.sort) {
            try self.collectSorted(temp, route, id, row);
            return true;
        }
        if (self.stats.matched <= self.request.offset) return true;
        const limit = self.request.limit orelse std.math.maxInt(usize);
        if (!self.stopped and self.stats.rows_returned < limit) {
            for (self.projection, self.projected) |pos, *value| value.* = row[pos];
            self.stats.rows_returned += 1;
            self.stopped = !try self.visitor(self.context, route, id, self.projected);
        }
        return self.request.total_count or (!self.stopped and self.stats.rows_returned < limit);
    }

    fn collectSorted(self: *Cursor, temp: Allocator, route: Table.Route, id: u64, row: []const Value) Error!void {
        if (self.request.limit == 0) return;
        const capacity = if (self.request.limit) |limit| self.request.offset +| limit else std.math.maxInt(usize);
        var key: format.Bytes = .empty;
        for (self.order) |order| {
            const value = try order.column.cell(temp, row[order.position]);
            try order.column.append(temp, &key, value);
        }
        const entry: Candidate = .{ .id = id, .route = route, .key = key.items, .values = &.{} };
        const full = self.candidates.count() == capacity;
        if (full and compareCandidate(entry, self.candidates.peek().?) != .lt) return;

        const allocator = self.storage.allocator;
        const owned_key = try allocator.dupe(u8, key.items);
        errdefer allocator.free(owned_key);
        const values = try allocator.alloc(Value, self.projection.len);
        errdefer allocator.free(values);
        var initialized: usize = 0;
        errdefer for (values[0..initialized]) |value| releaseValue(allocator, value);
        for (self.projection, values) |pos, *value| {
            value.* = try schema.copyValue(allocator, row[pos]);
            initialized += 1;
        }
        if (full) freeCandidate(allocator, self.candidates.pop().?);
        try self.candidates.push(allocator, .{ .id = id, .route = route, .key = owned_key, .values = values });
        self.stats.sort_buffer_peak = @max(self.stats.sort_buffer_peak, self.candidates.count());
    }

    fn finishSorted(self: *Cursor) Error!void {
        std.mem.sortUnstable(Candidate, self.candidates.items, {}, struct {
            fn less(_: void, a: Candidate, b: Candidate) bool {
                return compareCandidate(a, b) == .lt;
            }
        }.less);
        const start = @min(self.candidates.items.len, self.request.offset);
        const count = @min(self.candidates.items.len - start, self.request.limit orelse self.candidates.items.len);
        for (self.candidates.items[start..][0..count]) |record| {
            self.stats.rows_returned += 1;
            if (!try self.visitor(self.context, record.route, record.id, record.values)) break;
        }
    }
};

fn matchesAll(temp: Allocator, conditions: []const BoundPredicate, row: []const Value) Error!bool {
    for (conditions) |bound| {
        const predicate = bound.condition;
        if (!try matchesCell(temp, predicate, row[bound.position])) return false;
    }
    return true;
}

pub fn matchesCell(temp: Allocator, predicate: Predicate, raw: Value) Error!bool {
    return matches(predicate, try predicate.column().cell(temp, raw));
}

fn matches(predicate: Predicate, value: Value) bool {
    switch (predicate.op) {
        .is_null => return value == .null_value,
        .is_not_null => return value != .null_value,
        else => {},
    }
    if (value == .null_value) return false;
    if (value == .float and std.math.isNan(value.float)) return false;
    if (predicate.value == .float and std.math.isNan(predicate.value.float)) return false;
    switch (predicate.op) {
        .in, .not_in => {
            var has_null = false;
            for (predicate.values) |candidate| {
                if (candidate == .null_value) {
                    has_null = true;
                } else if (compare(value, candidate, predicate.collation) == .eq) {
                    return predicate.op == .in;
                }
            }
            return predicate.op == .not_in and !has_null;
        },
        .like, .not_like => return value == .text and predicate.value == .text and
            (like(value.text, predicate.value.text) == (predicate.op == .like)),
        .prefix => {
            if (value != .text or value.text.len < predicate.value.text.len) return false;
            return compare(.{ .text = value.text[0..predicate.value.text.len] }, predicate.value, predicate.collation) == .eq;
        },
        else => {},
    }
    const order = compare(value, predicate.value, predicate.collation);
    return switch (predicate.op) {
        .eq => order == .eq,
        .ne => order != .eq,
        .lt => order == .lt,
        .le => order != .gt,
        .gt => order == .gt,
        .ge => order != .lt,
        else => unreachable,
    };
}

pub fn compare(left: Value, right: Value, collation: indexing.Collation) std.math.Order {
    if (std.meta.activeTag(left) != std.meta.activeTag(right)) {
        // Keep mixed JSON scalar values in the same order as the tuple format.
        return std.math.order(@backingInt(std.meta.activeTag(formatPart(left))), @backingInt(std.meta.activeTag(formatPart(right))));
    }
    return switch (left) {
        .null_value => .eq,
        .boolean => |v| std.math.order(@intFromBool(v), @intFromBool(right.boolean)),
        .int => |v| std.math.order(v, right.int),
        .uint => |v| std.math.order(v, right.uint),
        .float => |v| std.math.order(v, right.float),
        .text => |v| if (collation == .ascii_nocase) std.ascii.orderIgnoreCase(v, right.text) else std.mem.order(u8, v, right.text),
        .bytes => |v| std.mem.order(u8, v, right.bytes),
    };
}

const formatPart = @import("../storage/tuple.zig").fromValue;

fn like(text: []const u8, pattern: []const u8) bool {
    var t: usize = 0;
    var p: usize = 0;
    var wildcard: ?usize = null;
    var retry: usize = 0;
    while (t < text.len) {
        if (p < pattern.len and pattern[p] == '%') {
            wildcard = p;
            p += 1;
            retry = t;
        } else if (p < pattern.len and (pattern[p] == '_' or std.ascii.toLower(pattern[p]) == std.ascii.toLower(text[t]))) {
            t += if (pattern[p] == '_') std.unicode.utf8ByteSequenceLength(text[t]) catch 1 else 1;
            p += 1;
        } else if (wildcard) |star| {
            retry += std.unicode.utf8ByteSequenceLength(text[retry]) catch 1;
            t = retry;
            p = star + 1;
        } else return false;
    }
    while (p < pattern.len and pattern[p] == '%') p += 1;
    return p == pattern.len;
}
