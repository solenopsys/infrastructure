const std = @import("std");
const indexed = @import("../table/indexed.zig");
const indexing = @import("../table/index.zig");
const records = @import("records.zig");
const Table = @import("../table/table.zig").Table;
const schema = @import("../entities/schema.zig");
const format = @import("../storage/format.zig");
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;
const Value = schema.Value;

pub const Key = struct {
    column: indexing.Column,
    transform: Transform = .identity,

    pub const Transform = union(enum) {
        identity,
        text_prefix: usize,
        integer_bucket: i64,
        coalesce_blank: []const u8,
    };
};

pub const Measure = struct {
    operation: Operation,
    /// For min/max, return this field of the winning row (first on ties).
    return_field: ?u32 = null,
    column: ?indexing.Column = null,
    where: []const records.Predicate = &.{},

    pub const Operation = enum { count, count_distinct, sum, avg, min, max };
};

pub const Order = struct {
    target: union(enum) { key: usize, measure: usize },
    direction: indexing.Direction = .asc,
};

pub const Having = struct {
    measure: usize,
    op: enum { eq, ne, lt, le, gt, ge, is_null, is_not_null },
    value: Datum = .null_value,

    fn matches(self: Having, actual: Datum) bool {
        switch (self.op) {
            .is_null => return actual == .null_value,
            .is_not_null => return actual != .null_value,
            else => {},
        }
        if (actual == .null_value or self.value == .null_value) return false;
        const comparison = compareDatum(actual, self.value);
        return switch (self.op) {
            .eq => comparison == .eq,
            .ne => comparison != .eq,
            .lt => comparison == .lt,
            .le => comparison != .gt,
            .gt => comparison == .gt,
            .ge => comparison != .lt,
            else => unreachable,
        };
    }
};

pub const Query = struct {
    filter: ?records.Filter = null,
    where: []const records.Predicate = &.{},
    any_of: []const []const records.Predicate = &.{},
    ids: Table.Range = .{},
    by: []const Key = &.{},
    measures: []const Measure,
    having: []const Having = &.{},
    order_by: []const Order = &.{},
    offset: usize = 0,
    limit: ?usize = null,
};

pub const Datum = union(enum) {
    null_value,
    count: u64,
    sum: Table.Summary.Sum,
    avg: f64,
    value: Value,
};

pub const Group = struct { keys: []const Value, measures: []const Datum };

pub const Result = struct {
    groups: []const Group,
    total_groups: usize,
    scan: records.Stats,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Result) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub fn run(table: indexed.IndexedTable, allocator: Allocator, request: Query) Error!Result {
    return aggregate(Single{ .table = table }, allocator, request);
}

const Single = struct {
    table: indexed.IndexedTable,
    fn scan(self: Single, query: records.Query, context: *Collector) Error!records.Stats {
        return self.table.scan(query, context, Collector.visit);
    }
};
fn aggregate(table: anytype, allocator: Allocator, request: Query) Error!Result {
    for (request.having) |condition| {
        if (condition.measure >= request.measures.len) return error.InvalidQuery;
    }
    for (request.order_by) |order| switch (order.target) {
        .key => |pos| if (pos >= request.by.len) return error.InvalidQuery,
        .measure => |pos| if (pos >= request.measures.len) return error.InvalidQuery,
    };
    var result = std.heap.ArenaAllocator.init(allocator);
    errdefer result.deinit();
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const temp = result.allocator();
    var selected: std.ArrayList(u32) = .empty;
    const selected_keys = try temp.alloc(usize, request.by.len);
    const selected_measures = try temp.alloc(?usize, request.measures.len);
    const returned = try temp.alloc(?usize, request.measures.len);
    const selected_conditions = try temp.alloc([]const usize, request.measures.len);
    for (request.by, selected_keys) |key, *pos| {
        if (key.transform == .integer_bucket and key.transform.integer_bucket <= 0) return error.InvalidQuery;
        pos.* = try select(temp, &selected, key.column.field);
    }
    for (request.measures, selected_measures, selected_conditions, returned) |measure, *pos, *conditions, *output| {
        if (measure.return_field != null and measure.operation != .min and measure.operation != .max) return error.InvalidQuery;
        output.* = if (measure.return_field) |id| try select(temp, &selected, id) else null;
        pos.* = if (measure.column) |column| try select(temp, &selected, column.field) else null;
        if (pos.* == null and measure.operation != .count) return error.InvalidQuery;
        const indices = try temp.alloc(usize, measure.where.len);
        for (measure.where, indices) |predicate, *index| index.* = try select(temp, &selected, predicate.field);
        conditions.* = indices;
    }
    var context: Collector = .{
        .request = request,
        .temp = temp,
        .scratch = &scratch,
        .returned = returned,
        .selected_keys = selected_keys,
        .selected_measures = selected_measures,
        .selected_conditions = selected_conditions,
        .key_values = try temp.alloc(Value, request.by.len),
    };
    if (request.by.len == 0) _ = try context.getGroup("");
    const stats = try table.scan(.{
        .ids = request.ids,
        .filter = request.filter,
        .where = request.where,
        .any_of = request.any_of,
        .select = selected.items,
    }, &context);
    var finished: std.ArrayList(Finished) = .empty;
    for (context.groups.keys(), context.groups.values()) |key, state| {
        const measures = try temp.alloc(Datum, state.measures.len);
        for (state.measures, measures, request.measures) |entry, *out, measure| out.* = entry.finish(measure.operation);
        for (request.having) |condition| {
            if (!condition.matches(measures[condition.measure])) break;
        } else try finished.append(temp, .{ .key = key, .group = .{ .keys = state.values, .measures = measures } });
    }
    std.mem.sortUnstable(Finished, finished.items, request, Finished.less);
    const start = @min(request.offset, finished.items.len);
    const length = @min(request.limit orelse finished.items.len, finished.items.len - start);
    const groups = try temp.alloc(Group, length);
    for (groups, finished.items[start..][0..length]) |*group, selected_group| group.* = selected_group.group;
    return .{ .groups = groups, .total_groups = finished.items.len, .scan = stats, .arena = result };
}

const Finished = struct {
    key: []const u8,
    group: Group,

    fn less(query: Query, a: Finished, b: Finished) bool {
        for (query.order_by) |order| {
            const comparison = switch (order.target) {
                .key => |pos| records.compare(a.group.keys[pos], b.group.keys[pos], query.by[pos].column.collation),
                .measure => |pos| compareDatum(a.group.measures[pos], b.group.measures[pos]),
            };
            if (comparison != .eq) return comparison == (if (order.direction == .asc) std.math.Order.lt else .gt);
        }
        return std.mem.order(u8, a.key, b.key) == .lt;
    }
};

fn compareDatum(left: Datum, right: Datum) std.math.Order {
    const lhs = std.meta.activeTag(left);
    const rhs = std.meta.activeTag(right);
    if (lhs != rhs) return std.math.order(@backingInt(lhs), @backingInt(rhs));
    return switch (left) {
        .null_value => .eq,
        .count => |n| std.math.order(n, right.count),
        .avg => |n| std.math.order(n, right.avg),
        .value => |value| records.compare(value, right.value, .binary),
        .sum => |sum| blk: {
            const other = right.sum;
            const a = std.meta.activeTag(sum);
            const b = std.meta.activeTag(other);
            if (a != b) break :blk std.math.order(@backingInt(a), @backingInt(b));
            break :blk switch (sum) {
                .int => |n| std.math.order(n, other.int),
                .uint => |n| std.math.order(n, other.uint),
                .float => |n| std.math.order(n, other.float),
            };
        },
    };
}

fn select(temp: Allocator, selected: *std.ArrayList(u32), field: u32) Error!usize {
    if (std.mem.indexOfScalar(u32, selected.items, field)) |index| return index;
    const index = selected.items.len;
    try selected.append(temp, field);
    return index;
}

const GroupState = struct { values: []const Value, measures: []Accumulator };

const Collector = struct {
    request: Query,
    temp: Allocator,
    scratch: *std.heap.ArenaAllocator,
    returned: []const ?usize,
    selected_keys: []const usize,
    selected_measures: []const ?usize,
    selected_conditions: []const []const usize,
    key_values: []Value,
    groups: std.StringArrayHashMapUnmanaged(GroupState) = .empty,

    fn getGroup(self: *Collector, key: []const u8) Error!*GroupState {
        const result = try self.groups.getOrPut(self.temp, key);
        if (!result.found_existing) {
            result.key_ptr.* = try self.temp.dupe(u8, key);
            const values = try self.temp.alloc(Value, self.key_values.len);
            for (self.key_values, values) |source, *target| target.* = try schema.copyValue(self.temp, source);
            const measures = try self.temp.alloc(Accumulator, self.request.measures.len);
            @memset(measures, .{});
            result.value_ptr.* = .{ .values = values, .measures = measures };
        }
        return result.value_ptr;
    }

    fn visit(ptr: ?*anyopaque, _: Table.Route, _: u64, row: []const Value) Error!bool {
        const self: *Collector = @ptrCast(@alignCast(ptr.?));
        return self.consume(row);
    }

    fn consume(self: *Collector, row: []const Value) Error!bool {
        defer _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        const temp = self.scratch.allocator();
        var bytes: format.Bytes = .empty;
        for (self.request.by, self.selected_keys, self.key_values) |key, pos, *out| {
            const value = try key.column.cell(temp, row[pos]);
            out.* = try transform(key.transform, value);
            try key.column.append(temp, &bytes, out.*);
        }
        const group = try self.getGroup(bytes.items);
        for (self.request.measures, self.selected_measures, self.selected_conditions, group.measures, self.returned) |measure, pos, conditions, *entry, output| {
            for (measure.where, conditions) |predicate, index| {
                if (!try records.matchesCell(temp, predicate, row[index])) break;
            } else if (pos) |index| {
                try entry.add(self.temp, temp, measure, try measure.column.?.cell(temp, row[index]), if (output) |i| row[i] else null);
            } else entry.count += 1;
        }
        return true;
    }
};

fn transform(kind: Key.Transform, value: Value) Error!Value {
    if (value == .null_value and kind != .coalesce_blank) return value;
    return switch (kind) {
        .identity => value,
        .coalesce_blank => |fallback| switch (value) {
            .null_value => .{ .text = fallback },
            .text => |text| if (text.len == 0) .{ .text = fallback } else value,
            else => error.InvalidQuery,
        },
        .text_prefix => |n| blk: {
            if (value != .text) return error.InvalidQuery;
            var end = @min(n, value.text.len);
            while (end < value.text.len and value.text[end] & 0xc0 == 0x80) end -= 1;
            break :blk .{ .text = value.text[0..end] };
        },
        .integer_bucket => |width| blk: {
            if (width <= 0 or value != .int) return error.InvalidQuery;
            break :blk .{ .int = std.math.mul(i64, @divFloor(value.int, width), width) catch return error.InvalidValue };
        },
    };
}

const Accumulator = struct {
    count: u64 = 0,
    sum: ?Table.Summary.Sum = null,
    associated: ?Value = null,
    extreme: Value = .null_value,
    distinct: std.StringHashMapUnmanaged(void) = .empty,

    fn add(self: *Accumulator, persistent: Allocator, scratch: Allocator, measure: Measure, value: Value, associated: ?Value) Error!void {
        if (value == .null_value) return;
        switch (measure.operation) {
            .count => self.count += 1,
            .count_distinct => {
                var bytes: format.Bytes = .empty;
                try measure.column.?.append(scratch, &bytes, value);
                const result = try self.distinct.getOrPut(persistent, bytes.items);
                if (!result.found_existing) result.key_ptr.* = try persistent.dupe(u8, bytes.items);
            },
            .sum, .avg => {
                const addend: Table.Summary.Sum = switch (value) {
                    .int => |v| .{ .int = v },
                    .uint => |v| .{ .uint = v },
                    .float => |v| .{ .float = v },
                    else => return error.InvalidQuery,
                };
                try self.addSum(addend);
                self.count += 1;
            },
            .min, .max => {
                const desired: std.math.Order = if (measure.operation == .min) .lt else .gt;
                if (self.extreme == .null_value or records.compare(value, self.extreme, measure.column.?.collation) == desired) {
                    switch (self.extreme) {
                        .text => |v| persistent.free(v),
                        .bytes => |v| persistent.free(v),
                        else => {},
                    }
                    self.extreme = try schema.copyValue(persistent, value);
                    if (associated) |v| self.associated = try schema.copyValue(persistent, v);
                }
            },
        }
    }

    fn addSum(self: *Accumulator, addend: Table.Summary.Sum) Error!void {
        if (self.sum) |*current| {
            if (std.meta.activeTag(current.*) != std.meta.activeTag(addend)) return error.InvalidQuery;
            switch (addend) {
                .int => |v| current.int = std.math.add(i128, current.int, v) catch return error.InvalidValue,
                .uint => |v| current.uint = std.math.add(u128, current.uint, v) catch return error.InvalidValue,
                .float => |v| current.float += v,
            }
        } else self.sum = addend;
    }
    fn merge(self: *Accumulator, a: Allocator, other: Accumulator, m: Measure) Error!void {
        switch (m.operation) {
            .count, .sum, .avg => {
                self.count = std.math.add(u64, self.count, other.count) catch return error.InvalidValue;
                if (other.sum) |sum| try self.addSum(sum);
            },
            .count_distinct => {
                var keys = other.distinct.keyIterator();
                while (keys.next()) |key| {
                    const item = try self.distinct.getOrPut(a, key.*);
                    if (!item.found_existing) item.key_ptr.* = try a.dupe(u8, key.*);
                }
            },
            .min, .max => try self.add(a, a, m, other.extreme, other.associated),
        }
    }

    fn finish(self: Accumulator, operation: Measure.Operation) Datum {
        return switch (operation) {
            .count => .{ .count = self.count },
            .count_distinct => .{ .count = self.distinct.count() },
            .sum => if (self.sum) |sum| .{ .sum = sum } else .null_value,
            .min, .max => if ((self.associated orelse self.extreme) == .null_value) .null_value else .{ .value = self.associated orelse self.extreme },
            .avg => if (self.sum) |sum| blk: {
                const num: f64 = switch (sum) {
                    .int => |v| @floatFromInt(v),
                    .uint => |v| @floatFromInt(v),
                    .float => |v| v,
                };
                break :blk .{ .avg = num / @as(f64, @floatFromInt(self.count)) };
            } else .null_value,
        };
    }
};

const join = @import("join.zig");

/// Each output alias names exactly one source field, even when IDs overlap.
pub const JoinedField = struct { id: u32, source: union(enum) { left: u32, right: u32 } };

pub fn runJoin(left: indexed.IndexedTable, right: indexed.IndexedTable, allocator: Allocator, link: join.Query, fields: []const JoinedField, request: Query) Error!Result {
    return runExchange(left, right, allocator, link, fields, request, 0);
}

pub fn runExchange(left: indexed.IndexedTable, right: indexed.IndexedTable, allocator: Allocator, link: join.Query, fields: []const JoinedField, request: Query, shard_count: usize) Error!Result {
    // Filters belong to the two inputs. Applying them after null extension changes left joins.
    if (request.filter != null or request.where.len != 0 or request.any_of.len != 0 or request.ids.start != null or request.ids.end != null or link.left.select != null or link.right_select != null) return error.InvalidQuery;
    for (fields, 0..) |field, i| {
        for (fields[0..i]) |prev| if (prev.id == field.id) return error.InvalidQuery;
        if (field.source == .right and (link.kind == .semi or link.kind == .anti)) return error.InvalidQuery;
    }
    return aggregate(Joined{ .shard_count = shard_count, .left = left, .right = right, .allocator = allocator, .link = link, .fields = fields }, allocator, request);
}

const Joined = struct {
    shard_count: usize,
    left: indexed.IndexedTable,
    right: indexed.IndexedTable,
    allocator: Allocator,
    link: join.Query,
    fields: []const JoinedField,

    fn scan(self: Joined, query: records.Query, context: *Collector) Error!records.Stats {
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const selected = query.select.?;
        var left: std.ArrayList(u32) = .empty;
        var right: std.ArrayList(u32) = .empty;
        const slots = try temp.alloc(Slot, selected.len);
        for (selected, slots) |id, *slot| {
            for (self.fields) |field| {
                if (field.id != id) continue;
                slot.* = switch (field.source) {
                    .left => |f| .{ .left = try select(temp, &left, f) },
                    .right => |f| .{ .right = try select(temp, &right, f) },
                };
                break;
            } else return error.UnknownField;
        }
        var link = self.link;
        link.left.select = left.items;
        link.right_select = right.items;
        var feed = Feed{ .slots = slots, .row = try temp.alloc(Value, slots.len), .context = context };
        feed.buckets = try temp.alloc(std.ArrayList([]const Value), self.shard_count);
        feed.temp = temp;
        @memset(feed.buckets, .empty);
        const stats = try join.exchange(self.left, self.right, link, &feed, Feed.visit, temp, self.shard_count);
        for (feed.buckets) |bucket| for (bucket.items) |row| {
            _ = try context.consume(row);
        };
        return stats.left;
    }
    const Slot = union(enum) { left: usize, right: usize };
    const Feed = struct {
        buckets: []std.ArrayList([]const Value) = &.{},
        temp: Allocator = undefined,
        slots: []const Slot,
        row: []Value,
        context: *Collector,
        fn visit(ptr: ?*anyopaque, _: u64, left: []const Value, _: ?u64, right: ?[]const Value) Error!bool {
            const self: *Feed = @ptrCast(@alignCast(ptr.?));
            for (self.slots, self.row) |slot, *v| v.* = switch (slot) {
                .left => |i| left[i],
                .right => |i| if (right) |r| r[i] else .null_value,
            };
            if (self.buckets.len == 0) return self.context.consume(self.row);
            var key: format.Bytes = .empty;
            for (self.context.request.by, self.context.selected_keys) |k, pos| {
                const v = try k.column.cell(self.temp, self.row[pos]);
                try k.column.append(self.temp, &key, try transform(k.transform, v));
            }
            const copy = try self.temp.alloc(Value, self.row.len);
            for (copy, self.row) |*out, v| out.* = try schema.copyValue(self.temp, v);
            try self.buckets[std.hash.Wyhash.hash(0, key.items) % self.buckets.len].append(self.temp, copy);
            return true;
        }
    };
};

test "bucket boundaries, nullable fallback, and conditional aggregate validation" {
    const t = std.testing;
    try t.expectEqual(-10, (try transform(.{ .integer_bucket = 10 }, .{ .int = -1 })).int);
    try t.expectError(error.InvalidQuery, transform(.{ .integer_bucket = 0 }, .{ .int = 1 }));
    try t.expectEqualStrings("unknown", (try transform(.{ .coalesce_blank = "unknown" }, .null_value)).text);
    try t.expectEqualStrings("a", (try transform(.{ .text_prefix = 2 }, .{ .text = "aй" })).text);
}
test "min by ignores null sort keys and retains winning null payload" {
    var acc = Accumulator{};
    const m = Measure{ .operation = .min, .column = .{ .field = 1 }, .return_field = 2 };
    const a = std.testing.allocator;
    try acc.add(a, a, m, .null_value, .{ .int = 1 });
    try acc.add(a, a, m, .{ .int = 3 }, .{ .int = 2 });
    try acc.add(a, a, m, .{ .int = 1 }, .null_value);
    try acc.add(a, a, m, .{ .int = 1 }, .{ .int = 5 });
    try std.testing.expectEqual(.null_value, acc.finish(.min));
}

const shards = @import("shards.zig");
const partitions = @import("../table/partitions.zig");
const blocks = @import("../storage/blocks.zig");

/// Parallel block scan. Each worker collects raw measures; HAVING, sorting
/// and pagination run once after deterministic merging of the input ranges.
pub fn runParallel(table: indexed.IndexedTable, allocator: Allocator, io: std.Io, workers: u32, request: Query) Error!Result {
    if (workers == 0) return error.InvalidQuery;
    return aggregate(Parallel{ .table = table, .io = io, .workers = workers }, allocator, request);
}

const Parallel = struct {
    table: indexed.IndexedTable,
    io: std.Io,
    workers: u32,

    fn scan(self: Parallel, query: records.Query, context: *Collector) Error!records.Stats {
        var file = self.table.store.fileSession();
        defer if (file) |*session| session.deinit();
        const store = if (file) |*session| session else self.table.store;
        var arena = std.heap.ArenaAllocator.init(store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const state = (try self.table.load(store, temp)).rows.state;
        const bounds = partitions.Bounds.init(query.ids, state.partition_width) orelse return self.table.scan(query, context, Collector.visit);
        const roots = try shards.plan(store, temp, state.directory, state.shards, bounds.partitions.view());
        const groups = partitions.Bounds.init(query.ids, @import("../entities/column_group.zig").size).?;
        const column = state.layout == .column;
        const jobs = try shards.adapt(store, temp, roots, self.workers, if (column) groups.partitions.view() else bounds.rows.view(), column);
        if (jobs.len == 0) return self.table.scan(query, context, Collector.visit);
        // Share one accumulator per worker, including when the tree has many leaves.
        const parts = try temp.alloc(Partial, @min(self.workers, jobs.len));
        for (parts) |*part| part.* = .{};
        defer for (parts) |*part| part.arena.deinit();
        const work = Work{ .snapshot = self.table.snapshot, .query = query, .parts = parts, .template = context };
        const workers = try shards.execute(self.table.store, temp, self.io, self.workers, jobs, work, Work.visit);
        var stats = records.Stats{ .table_partitions = roots.len, .workers = workers };
        for (parts) |*part| {
            stats.groups_pruned += part.stats.groups_pruned;
            stats.rows_examined += part.stats.rows_examined;
            stats.rows_returned += part.stats.rows_returned;
            for (part.groups.keys(), part.groups.values()) |key, source| {
                @memcpy(context.key_values, source.values);
                const target = try context.getGroup(key);
                for (target.measures, source.measures, context.request.measures) |*dst, src, m| try dst.merge(context.temp, src, m);
            }
        }
        return stats;
    }
    const Partial = struct {
        arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator),
        groups: std.StringArrayHashMapUnmanaged(GroupState) = .empty,
        stats: records.Stats = .{},
    };
    const Work = struct {
        snapshot: blocks.Hash,
        query: records.Query,
        parts: []Partial,
        template: *const Collector,

        fn visit(store: *blocks.Store, work: Work, job: shards.Job, _: usize) Error!void {
            const part = &work.parts[job.target.shard];
            var scratch = std.heap.ArenaAllocator.init(store.allocator);
            defer scratch.deinit();
            var collector = work.template.*;
            collector.scratch = &scratch;
            collector.temp = part.arena.allocator();
            collector.groups = part.groups;
            collector.key_values = try store.allocator.alloc(Value, collector.key_values.len);
            defer store.allocator.free(collector.key_values);
            const stats = try records.scanJob(.{ .store = store, .snapshot = work.snapshot }, work.query, &collector, Collector.visit, job);
            part.groups = collector.groups;
            part.stats.groups_pruned += stats.groups_pruned;
            part.stats.rows_examined += stats.rows_examined;
            part.stats.rows_returned += stats.rows_returned;
        }
    };
};

test "partial accumulator detects overflow and combines weighted means" {
    const t = std.testing;
    var acc = Accumulator{ .sum = .{ .int = std.math.maxInt(i128) } };
    try t.expectError(error.InvalidValue, acc.addSum(.{ .int = 1 }));
    acc = .{ .sum = .{ .int = 5 }, .count = 1 };
    try acc.merge(t.allocator, .{ .sum = .{ .int = 4 }, .count = 2 }, .{ .operation = .avg, .column = .{ .field = 1 } });
    try t.expectEqual(3.0, acc.finish(.avg).avg);
}
