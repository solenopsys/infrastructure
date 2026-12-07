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
    const selected_conditions = try temp.alloc([]const usize, request.measures.len);
    for (request.by, selected_keys) |key, *pos| pos.* = try select(temp, &selected, key.column.field);
    for (request.measures, selected_measures, selected_conditions) |measure, *pos, *conditions| {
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
        .selected_keys = selected_keys,
        .selected_measures = selected_measures,
        .selected_conditions = selected_conditions,
        .key_values = try temp.alloc(Value, request.by.len),
    };
    if (request.by.len == 0) _ = try context.getGroup("");
    const stats = try table.scan(.{
        .ids = request.ids,
        .where = request.where,
        .any_of = request.any_of,
        .select = selected.items,
    }, &context, Collector.visit);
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
        defer _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        const temp = self.scratch.allocator();
        var bytes: format.Bytes = .empty;
        for (self.request.by, self.selected_keys, self.key_values) |key, pos, *out| {
            const value = try key.column.cell(temp, row[pos]);
            out.* = try transform(key.transform, value);
            try key.column.append(temp, &bytes, out.*);
        }
        const group = try self.getGroup(bytes.items);
        for (self.request.measures, self.selected_measures, self.selected_conditions, group.measures) |measure, pos, conditions, *entry| {
            for (measure.where, conditions) |predicate, index| {
                if (!try records.matchesCell(temp, predicate, row[index])) break;
            } else if (pos) |index| {
                try entry.add(self.temp, temp, measure, try measure.column.?.cell(temp, row[index]));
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
    extreme: Value = .null_value,
    distinct: std.StringHashMapUnmanaged(void) = .empty,

    fn add(self: *Accumulator, persistent: Allocator, scratch: Allocator, measure: Measure, value: Value) Error!void {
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
                if (self.sum) |*current| {
                    if (std.meta.activeTag(current.*) != std.meta.activeTag(addend)) return error.InvalidQuery;
                    switch (addend) {
                        .int => |v| current.int += v,
                        .uint => |v| current.uint += v,
                        .float => |v| current.float += v,
                    }
                } else self.sum = addend;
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
                }
            },
        }
    }

    fn finish(self: Accumulator, operation: Measure.Operation) Datum {
        return switch (operation) {
            .count => .{ .count = self.count },
            .count_distinct => .{ .count = self.distinct.count() },
            .sum => if (self.sum) |sum| .{ .sum = sum } else .null_value,
            .min, .max => if (self.extreme == .null_value) .null_value else .{ .value = self.extreme },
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
