const BoundsInfo = @import("../entities/bounds.zig").Bounds;
const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const schema = @import("../entities/schema.zig");
const groups = @import("../entities/column_group.zig");
const tree = @import("../storage/tree.zig");
const partitions = @import("../table/partitions.zig");
const directory = @import("../storage/directory.zig");
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const Hash = blocks.Hash;
const Store = blocks.Store;
const Value = schema.Value;
const State = partitions.State;
const Bounds = partitions.Bounds;
const Range = partitions.Range;
const Route = directory.Route;

pub const Predicate = struct {
    field: u32,
    op: Op,
    operand: Value = .null_value,

    pub const Op = enum { eq, ne, lt, le, gt, ge, is_null, is_not_null };
};

pub const Query = struct {
    ids: Range = .{},
    where: []const Predicate = &.{},
    select: ?[]const u32 = null,
    limit: ?usize = null,
};

pub const ScanStats = struct {
    groups_pruned: usize = 0,
    partitions: usize = 0,
    rows_examined: usize = 0,
    rows_returned: usize = 0,
};

pub const Visitor = *const fn (?*anyopaque, Route, u64, []const Value) Error!bool;

pub fn scan(source: *Store, state: State, query: Query, context: ?*anyopaque, visitor: Visitor) Error!ScanStats {
    return scanJob(source, state, query, context, visitor, null);
}

pub fn scanJob(source: *Store, state: State, query: Query, context: ?*anyopaque, visitor: Visitor, job: ?@import("shards.zig").Job) Error!ScanStats {
    var file = source.fileSession();
    defer if (file) |*session| session.deinit();
    const storage = if (file) |*session| session else source;
    var arena = std.heap.ArenaAllocator.init(storage.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const layout = try schema.load(storage, temp, state.definition);
    const selected = try schema.selectFields(temp, layout, query.select);
    const projected = try temp.alloc(Value, selected.len);
    const filters = try Filter.bindAll(temp, layout, query.where);
    const bounds = Bounds.init(query.ids, state.partition_width) orelse return .{};
    if (query.limit == 0) return .{};
    var scratch = std.heap.ArenaAllocator.init(storage.allocator);
    defer scratch.deinit();
    var cursor: Cursor = .{
        .state = state,
        .store = storage,
        .layout = layout,
        .filters = filters,
        .selected = selected,
        .projected = projected,
        .scratch = &scratch,
        .row_range = bounds.rows.view(),
        .limit = query.limit,
        .context = context,
        .visitor = visitor,
    };
    if (job) |j| {
        if (j.group) |g| try cursor.runGroup(j.target, g, j.root) else _ = try cursor.runPartition(j.target, j.root);
    } else _ = try tree.scan(storage, state.directory, bounds.partitions.view(), &cursor, Cursor.visitPartition);
    return cursor.stats;
}

pub const Summary = struct {
    count: usize = 0,
    non_null: usize = 0,
    sum: ?Sum = null,

    pub const Sum = union(enum) { int: i128, uint: u128, float: f64 };

    fn addRow(summary: *Summary, values: []const Value) Error!void {
        summary.count += 1;
        if (values.len == 0 or values[0] == .null_value) return;
        summary.non_null += 1;
        if (summary.sum) |*sum| {
            switch (values[0]) {
                .int => |n| sum.int += @as(i128, n),
                .uint => |n| sum.uint += @as(u128, n),
                .float => |n| sum.float += n,
                else => return error.InvalidQuery,
            }
        } else {
            summary.sum = switch (values[0]) {
                .int => |n| .{ .int = @as(i128, n) },
                .uint => |n| .{ .uint = @as(u128, n) },
                .float => |n| .{ .float = n },
                else => return error.InvalidQuery,
            };
        }
    }

    pub fn visit(context: ?*anyopaque, _: Route, _: u64, values: []const Value) Error!bool {
        const self: *Summary = @ptrCast(@alignCast(context.?));
        try self.addRow(values);
        return true;
    }

    pub fn merge(summary: *Summary, partial: Summary) void {
        summary.count += partial.count;
        summary.non_null += partial.non_null;
        const right = partial.sum orelse return;
        if (summary.sum) |*left| {
            switch (right) {
                .int => |n| left.int += n,
                .uint => |n| left.uint += n,
                .float => |n| left.float += n,
            }
        } else {
            summary.sum = right;
        }
    }
};

const Summarizer = struct {
    total: Summary = .{},
    partial: Summary = .{},
    partition: ?u64 = null,

    fn visit(context: ?*anyopaque, target: Route, _: u64, values: []const Value) Error!bool {
        const self: *Summarizer = @ptrCast(@alignCast(context.?));
        if (self.partition != target.partition) {
            self.total.merge(self.partial);
            self.partial = .{};
            self.partition = target.partition;
        }
        try self.partial.addRow(values);
        return true;
    }

    fn finish(self: *Summarizer) Summary {
        self.total.merge(self.partial);
        return self.total;
    }
};

pub fn summarize(source: *Store, state: State, ids: Range, where: []const Predicate, field: ?u32) Error!Summary {
    var result: Summarizer = .{};
    const selected = if (field) |id| [1]u32{id} else null;
    if (field) |id| try checkNumeric(source, state, id);
    _ = try scan(source, state, .{
        .ids = ids,
        .where = where,
        .select = if (selected) |*fields| fields else &.{},
    }, &result, Summarizer.visit);
    return result.finish();
}

fn checkNumeric(source: *Store, state: State, id: u32) Error!void {
    var file = source.fileSession();
    defer if (file) |*session| session.deinit();
    const storage = if (file) |*session| session else source;
    var arena = std.heap.ArenaAllocator.init(storage.allocator);
    defer arena.deinit();
    const layout = try schema.load(storage, arena.allocator(), state.definition);
    _ = try numericIndex(layout, id);
}

pub const Filter = struct {
    index: usize,
    field: schema.Field,
    op: Predicate.Op,
    operand: Value,

    pub fn bindAll(temp: Allocator, layout: schema.Layout, conditions: []const Predicate) Error![]const Filter {
        const filters = try temp.alloc(Filter, conditions.len);
        for (filters, conditions) |*filter, condition| filter.* = try bind(layout, condition);
        return filters;
    }

    fn bind(layout: schema.Layout, condition: Predicate) Error!Filter {
        const index = layout.find(condition.field) orelse return error.UnknownField;
        const field = layout.fields[index];
        switch (condition.op) {
            .is_null, .is_not_null => {
                if (condition.operand != .null_value) return error.InvalidQuery;
            },
            else => {
                if (condition.operand == .null_value or !field.accepts(condition.operand)) return error.InvalidQuery;
            },
        }
        return .{ .index = index, .field = field, .op = condition.op, .operand = condition.operand };
    }

    fn possible(self: Filter, bounds: ?BoundsInfo) bool {
        const b = bounds orelse return true;
        const v = BoundsInfo.key(self.operand) orelse return true;
        return switch (self.op) {
            .eq => b.min <= v and v <= b.max,
            .ne => b.min != v or b.max != v,
            .lt => b.min < v,
            .le => b.min <= v,
            .gt => b.max > v,
            .ge => b.max >= v,
            .is_null, .is_not_null => true,
        };
    }

    fn matches(self: Filter, value: Value) bool {
        switch (self.op) {
            .is_null => return value == .null_value,
            .is_not_null => return value != .null_value,
            else => {},
        }
        if (value == .null_value) return false;
        const order: std.math.Order = switch (value) {
            .null_value => unreachable,
            .boolean => |v| std.math.order(@intFromBool(v), @intFromBool(self.operand.boolean)),
            .int => |v| std.math.order(v, self.operand.int),
            .uint => |v| std.math.order(v, self.operand.uint),
            .float => |v| if (std.math.isNan(v) or std.math.isNan(self.operand.float)) return false else std.math.order(v, self.operand.float),
            .text => |v| std.mem.order(u8, v, self.operand.text),
            .bytes => |v| std.mem.order(u8, v, self.operand.bytes),
        };
        return switch (self.op) {
            .eq => order == .eq,
            .ne => order != .eq,
            .lt => order == .lt,
            .le => order != .gt,
            .gt => order == .gt,
            .ge => order != .lt,
            .is_null, .is_not_null => unreachable,
        };
    }
};

pub const Cursor = struct {
    state: State,
    store: *Store,
    layout: schema.Layout,
    filters: []const Filter,
    selected: []const usize,
    projected: []Value,
    scratch: *std.heap.ArenaAllocator,
    row_range: tree.Range,
    limit: ?usize,
    context: ?*anyopaque,
    visitor: Visitor,
    active: Route = undefined,
    stats: ScanStats = .{},

    fn visitPartition(context: ?*anyopaque, key: []const u8, value: []const u8) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(context.?));
        return self.runPartition(directory.route(self.state.shards, try directory.readKey(key)), try directory.readHash(value));
    }

    pub fn runPartition(self: *Cursor, route: Route, root: Hash) Error!bool {
        self.active = route;
        self.stats.partitions += 1;
        switch (self.state.layout) {
            .row => return tree.scan(self.store, root, self.row_range, self, visitRow),
            .column => {
                const ids = try self.rowBounds();
                const bounds = Bounds.init(ids, groups.size) orelse return true;
                return tree.scan(self.store, root, bounds.partitions.view(), self, visitGroup);
            },
        }
    }

    fn rowBounds(self: *const Cursor) Error!Range {
        return .{
            .start = if (self.row_range.start) |key| try directory.readKey(key) else null,
            .end = if (self.row_range.end) |key| try directory.readKey(key) else null,
        };
    }

    pub fn runGroup(self: *Cursor, route: Route, group: u64, hash: Hash) Error!void {
        self.active = route;
        _ = try visitGroup(self, &directory.keyFor(group), &hash);
    }

    fn visitGroup(context: ?*anyopaque, key: []const u8, value: []const u8) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(context.?));
        const group_id = try directory.readKey(key);
        if (group_id > std.math.maxInt(u64) / groups.size) return error.BadFormat;
        const base = group_id * groups.size;
        const ids = try self.rowBounds();
        const start = @max(ids.start orelse base, base) - base;
        if (start >= groups.size) return true;
        const end = if (ids.end) |upper| @min(upper -| base, groups.size) else groups.size;
        if (start >= end) return true;

        defer _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        var reader = try groups.Reader.open(
            self.store,
            self.scratch.allocator(),
            try directory.readHash(value),
            self.state.definition,
            self.layout.fields,
        );
        defer reader.close();

        for (self.filters) |f| {
            if (!f.possible(reader.bounds[f.index])) {
                self.stats.groups_pruned += 1;
                return true;
            }
        }
        var iterator = reader.iterator(@intCast(start));
        rows: while (iterator.next()) |position| {
            if (position.slot >= end) break;
            const id = base + position.slot;
            if (id / self.state.partition_width != self.active.partition) return error.BadFormat;
            self.stats.rows_examined += 1;
            for (self.filters) |filter| {
                if (!filter.matches(try reader.get(filter.index, position.index))) continue :rows;
            }
            for (self.selected, self.projected) |index, *output| {
                output.* = try reader.get(index, position.index);
            }
            if (!try self.emit(id)) return false;
        }
        return true;
    }

    fn visitRow(context: ?*anyopaque, key: []const u8, value: []const u8) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(context.?));
        const id = try directory.readKey(key);
        if (id / self.state.partition_width != self.active.partition) return error.BadFormat;
        self.stats.rows_examined += 1;
        defer _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        if (self.filters.len != 0 or self.projected.len != 0) {
            const row = try schema.openRow(self.store, self.scratch.allocator(), self.state.definition, self.layout, value);
            for (self.filters) |filter| {
                if (!filter.matches(try row.get(filter.index, filter.field))) return true;
            }
            for (self.selected, self.projected) |index, *output| output.* = try row.get(index, self.layout.fields[index]);
        }
        return self.emit(id);
    }

    fn emit(self: *Cursor, id: u64) Error!bool {
        self.stats.rows_returned += 1;
        if (!try self.visitor(self.context, self.active, id, self.projected)) return false;
        return self.limit != self.stats.rows_returned;
    }
};

pub fn numericIndex(layout: schema.Layout, id: u32) Error!usize {
    const index = layout.find(id) orelse return error.UnknownField;
    return switch (layout.fields[index].kind) {
        .int, .uint, .float => index,
        else => error.InvalidQuery,
    };
}

test "group pruning is conservative for all comparison boundaries" {
    const t = std.testing;
    const field = schema.Field{ .id = 1, .kind = .uint, .name = "ts" };
    const b = BoundsInfo{ .min = 10, .max = 20 };
    for ([_]Predicate.Op{ .eq, .ne, .lt, .le, .gt, .ge }) |op| {
        for (8..23) |operand| {
            const f = Filter{ .index = 0, .field = field, .op = op, .operand = .{ .uint = operand } };
            try t.expect(f.possible(null));
            var found = false;
            for (10..21) |candidate| if (f.matches(.{ .uint = candidate })) {
                found = true;
            };
            try t.expectEqual(found, f.possible(b));
        }
    }
}
