//! Versioned, topologically ordered read plan. References are indexes into nodes.
//! A report reads one catalog view, including both sides of a join.
const std = @import("std");
const Allocator = std.mem.Allocator;
const schema = @import("../entities/schema.zig");
const records = @import("records.zig");
const Store = @import("../storage/blocks.zig").Store;
const View = @import("../catalog/catalog.zig").View;
const Table = @import("../table/indexed.zig").IndexedTable;
const group = @import("group.zig");
const join = @import("join.zig");
const Error = @import("../errors.zig").Error;

pub const Report = struct {
    version: u16 = 1,
    nodes: []const Node,

    pub const Source = struct { name: []const u8, where: []const Table.Predicate = &.{} };
    pub const Link = struct {
        left: usize,
        right: usize,
        kind: @FieldType(join.Query, "kind") = .inner,
        left_fields: []const u32,
        right_index: []const u8 = "",
        fields: []const group.JoinedField,
    };
    pub const Node = union(enum) {
        scan: Source,
        join: Link,
        aggregate: struct { input: usize, query: group.Query },
    };

    pub fn validate(self: Report) Error!void {
        if (self.version != 1 or self.nodes.len < 2 or self.nodes[self.nodes.len - 1] != .aggregate) return error.InvalidQuery;
        for (self.nodes, 0..) |node, i| switch (node) {
            .scan => |s| if (s.name.len == 0) return error.InvalidName,
            .join => |l| if (l.left >= i or l.right >= i or self.nodes[l.left] == .aggregate or self.nodes[l.right] != .scan or l.left_fields.len == 0 or l.fields.len == 0) return error.InvalidQuery,
            .aggregate => |a| if (a.input >= i or self.nodes[a.input] == .aggregate or a.query.where.len != 0 or a.query.any_of.len != 0) return error.InvalidQuery,
        };
    }

    // The envelope requires an explicit version, including for default v1.
    const Wire = struct { version: u16, nodes: []const Node };
    pub fn encode(self: Report, alloc: Allocator) Error![]u8 {
        try self.validate();
        return std.json.Stringify.valueAlloc(alloc, Wire{ .version = self.version, .nodes = self.nodes }, .{ .emit_strings_as_arrays = true });
    }
    pub fn decode(arena: Allocator, bytes: []const u8) Error!Report {
        const wire = std.json.parseFromSliceLeaky(Wire, arena, bytes, .{ .allocate = .alloc_always }) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.InvalidQuery;
        const plan = Report{ .version = wire.version, .nodes = wire.nodes };
        try plan.validate();
        return plan;
    }

    /// Host-supplied predicates apply to every scan, including repeated uses
    /// of a source. The returned plan borrows both inputs and the query arena.
    pub fn restrict(self: Report, arena: Allocator, allowed: []const Source) Error!Report {
        try self.validate();
        const nodes = try arena.dupe(Node, self.nodes);
        for (nodes) |*node| {
            if (node.* != .scan) continue;
            var rule: ?Source = null;
            for (allowed) |candidate| {
                if (!std.mem.eql(u8, candidate.name, node.scan.name)) continue;
                if (rule != null) return error.InvalidQuery;
                rule = candidate;
            }
            const required = (rule orelse return error.InvalidQuery).where;
            const conditions = try arena.alloc(Table.Predicate, required.len + node.scan.where.len);
            @memcpy(conditions[0..required.len], required);
            @memcpy(conditions[required.len..], node.scan.where);
            node.scan.where = conditions;
        }
        return .{ .version = self.version, .nodes = nodes };
    }

    const Input = struct {
        layout: schema.Layout,
        table: Table = undefined,
        where: []const Table.Predicate = &.{},
        fn field(self: Input, id: u32) Error!schema.Field {
            return self.layout.fields[self.layout.find(id) orelse return error.UnknownField];
        }
    };
    fn bind(self: Report, view: View, temp: Allocator) Error![]Input {
        try self.validate();
        const inputs = try temp.alloc(Input, self.nodes.len);
        for (self.nodes, 0..) |node, i| switch (node) {
            .scan => |s| {
                const table = try view.indexedTable(s.name);
                const state = try table.load(table.store, temp);
                const layout = try schema.load(table.store, temp, state.rows.state.definition);
                var binder = records.Binder{ .temp = temp, .layout = layout };
                _ = try binder.bindPredicates(s.where);
                inputs[i] = .{ .table = table, .layout = layout, .where = s.where };
            },
            .join => |l| {
                const left = inputs[l.left];
                const right = inputs[l.right];
                const state = try right.table.load(right.table.store, temp);
                const idx = for (state.indexes) |idx| {
                    if (std.mem.eql(u8, idx.definition.name, l.right_index)) break idx.definition;
                } else return error.MissingEntity;
                if (idx.where_not_null.len != 0 or idx.columns.len < l.left_fields.len) return error.InvalidQuery;
                for (l.left_fields, idx.columns[0..l.left_fields.len]) |id, c| {
                    const from = try left.field(id);
                    const to = try right.field(c.field);
                    if (c.json_path.len == 0 and from.kind != to.kind) return error.InvalidQuery;
                }
                var layout = schema.Layout{ .fields = try temp.alloc(schema.Field, l.fields.len), .offsets = &.{}, .row_header = 0, .previous = null };
                for (l.fields, layout.fields, 0..) |f, *out, n| {
                    if (f.id == 0 or layout.find(f.id) != null) return error.InvalidQuery;
                    if (f.source == .right and (l.kind == .semi or l.kind == .anti)) return error.InvalidQuery;
                    const src = switch (f.source) {
                        .left => |id| try left.field(id),
                        .right => |id| try right.field(id),
                    };
                    out.* = .{ .id = f.id, .kind = src.kind, .nullable = true, .name = try std.fmt.allocPrint(temp, "f{d}", .{f.id}) };
                    try layout.slots.put(temp, f.id, n);
                }
                inputs[i] = .{ .layout = layout };
            },
            .aggregate => |a| {
                const input = inputs[a.input];
                var binder = records.Binder{ .temp = temp, .layout = input.layout };
                if (self.nodes[a.input] == .join and (a.query.filter != null or a.query.ids.start != null or a.query.ids.end != null)) return error.InvalidQuery;
                if (a.query.filter) |filter| try records.validateFilter(&binder, filter);
                for (a.query.having) |h| if (h.measure >= a.query.measures.len) return error.InvalidQuery;
                for (a.query.order_by) |o| switch (o.target) {
                    .key => |pos| if (pos >= a.query.by.len) return error.InvalidQuery,
                    .measure => |pos| if (pos >= a.query.measures.len) return error.InvalidQuery,
                };
                for (a.query.by) |k| {
                    const f = try input.field(k.column.field);
                    if ((k.column.collation != .binary or k.column.json_path.len != 0) and f.kind != .text) return error.InvalidQuery;
                    switch (k.transform) {
                        .integer_bucket => |width| if (width <= 0 or (k.column.json_path.len == 0 and f.kind != .int)) return error.InvalidQuery,
                        .text_prefix, .coalesce_blank => if (f.kind != .text) return error.InvalidQuery,
                        .identity => {},
                    }
                }
                for (a.query.measures) |m| {
                    _ = try binder.bindPredicates(m.where);
                    if (m.return_field) |id| _ = try input.field(id);
                    if (m.column) |c| {
                        const f = try input.field(c.field);
                        if ((c.collation != .binary or c.json_path.len != 0) and f.kind != .text) return error.InvalidQuery;
                        if (c.json_path.len == 0 and (m.operation == .sum or m.operation == .avg)) switch (f.kind) {
                            .int, .uint, .float => {},
                            else => return error.InvalidQuery,
                        };
                    } else if (m.operation != .count) return error.InvalidQuery;
                }
            },
        };
        return inputs;
    }

    pub const Results = struct {
        items: []group.Result,
        allocator: Allocator,
        pub fn deinit(self: *Results) void {
            for (self.items) |*item| item.deinit();
            self.allocator.free(self.items);
        }
    };

    /// A join can feed later indexed probes and several independent reductions.
    /// Temporary tables are private to this execution and never published.
    pub fn runAll(self: Report, view: View, alloc: Allocator) Error!Results {
        return self.runAllWithExchange(view, alloc, 0);
    }

    pub fn runAllWithExchange(self: Report, view: View, alloc: Allocator, shards: usize) Error!Results {
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const temp = arena.allocator();
        const inputs = try self.bind(view, temp);
        var store = Store.init(alloc);
        defer store.deinit();
        var results: std.ArrayList(group.Result) = .empty;
        errdefer {
            for (results.items) |*r| r.deinit();
            results.deinit(alloc);
        }
        for (self.nodes, 0..) |node, i| switch (node) {
            .scan => {},
            .join => |l| {
                const left = inputs[l.left];
                const right = inputs[l.right];
                var table = try Table.create(&store, .{ .table = .{ .partition_width = 256 } }, inputs[i].layout.fields);
                var scratch = std.heap.ArenaAllocator.init(alloc);
                defer scratch.deinit();
                var sink = Sink{ .scratch = &scratch, .table = &table, .fields = l.fields, .left = left.layout, .right = right.layout, .batch = try temp.alloc(Table.Input, 128) };
                _ = try join.exchange(left.table, right.table, .{ .kind = l.kind, .left = .{ .where = left.where }, .left_fields = l.left_fields, .right_index = l.right_index, .right_where = right.where }, &sink, Sink.visit, alloc, shards);
                try sink.flush();
                inputs[i].table = table;
            },
            .aggregate => |a| {
                const input = inputs[a.input];
                var q = a.query;
                q.where = input.where;
                try results.ensureUnusedCapacity(alloc, 1);
                results.appendAssumeCapacity(try group.run(input.table, alloc, q));
            },
        };
        return .{ .items = try results.toOwnedSlice(alloc), .allocator = alloc };
    }

    const Sink = struct {
        table: *Table,
        fields: []const group.JoinedField,
        left: schema.Layout,
        right: schema.Layout,
        batch: []Table.Input,
        used: usize = 0,
        scratch: *std.heap.ArenaAllocator,
        fn flush(self: *Sink) Error!void {
            if (self.used == 0) return;
            try self.table.putBatch(self.batch[0..self.used]);
            self.used = 0;
            _ = self.scratch.reset(.{ .retain_with_limit = 65536 });
        }
        fn visit(ptr: ?*anyopaque, _: u64, left: []const schema.Value, _: ?u64, right: ?[]const schema.Value) Error!bool {
            const self: *Sink = @ptrCast(@alignCast(ptr.?));
            const a = self.scratch.allocator();
            const row = try a.alloc(schema.Value, self.fields.len);
            for (self.fields, row) |f, *cell| cell.* = try schema.copyValue(a, switch (f.source) {
                .left => |id| left[self.left.find(id).?],
                .right => |id| if (right) |r| r[self.right.find(id).?] else .null_value,
            });
            self.batch[self.used] = .{ .values = row };
            self.used += 1;
            if (self.used == self.batch.len) try self.flush();
            return true;
        }
    };

    pub fn run(self: Report, view: View, allocator: Allocator) Error!group.Result {
        return self.runWithExchange(view, allocator, 0);
    }

    /// Zero uses an indexed probe. A positive count routes matching keys to
    /// the same local partition before computing the final groups.
    pub fn runWithExchange(self: Report, view: View, allocator: Allocator, shards: usize) Error!group.Result {
        try self.validate();
        const a = self.nodes[self.nodes.len - 1].aggregate;
        for (self.nodes[0 .. self.nodes.len - 1]) |node| if (node == .aggregate) return error.InvalidQuery;
        if (self.nodes[a.input] == .join and self.nodes[self.nodes[a.input].join.left] == .join) {
            const all = try self.runAllWithExchange(view, allocator, shards);
            defer allocator.free(all.items);
            return all.items[0];
        }
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        _ = try self.bind(view, arena.allocator());
        switch (self.nodes[a.input]) {
            .scan => |src| {
                var q = a.query;
                q.where = src.where;
                return group.run(try view.indexedTable(src.name), allocator, q);
            },
            .join => |link| {
                const l = self.nodes[link.left].scan;
                const r = self.nodes[link.right].scan;
                return group.runExchange(try view.indexedTable(l.name), try view.indexedTable(r.name), allocator, .{
                    .kind = link.kind,
                    .left = .{ .where = l.where },
                    .left_fields = link.left_fields,
                    .right_index = link.right_index,
                    .right_where = r.where,
                }, link.fields, a.query, shards);
            },
            .aggregate => unreachable,
        }
    }
};

test "report rejects cycles, unsupported versions and dangling inputs before access" {
    const t = std.testing;
    var nodes = [_]Report.Node{ .{ .scan = .{ .name = "items" } }, .{ .aggregate = .{ .input = 0, .query = .{ .measures = &.{} } } } };
    const plan = Report{ .nodes = &nodes };
    try plan.validate();
    try t.expectError(error.InvalidQuery, (Report{ .version = 2, .nodes = &nodes }).validate());
    nodes[1].aggregate.input = 1;
    try t.expectError(error.InvalidQuery, plan.validate());
    nodes[1].aggregate.input = 9;
    try t.expectError(error.InvalidQuery, plan.validate());
    try t.expectError(error.InvalidQuery, (Report{ .nodes = nodes[1..] }).validate());
}

test "wire format rejects missing, unknown and cyclic plans" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "{}", "{\"nodes\":[]}", "{\"version\":2,\"nodes\":[]}", "{\"version\":1,\"nodes\":[{\"unknown\":{}}]}" }) |bytes|
        try std.testing.expectError(error.InvalidQuery, Report.decode(arena.allocator(), bytes));
}

test "report policy binds both sides, preserves client filters and fails closed" {
    const plan = @import("../workloads/usage.zig").usage;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const scope = [_]Report.Source{ .{ .name = "links" }, .{ .name = "events", .where = &.{.{ .field = 2, .op = .eq, .value = .{ .text = "me" } }} } };
    try std.testing.expectError(error.InvalidQuery, plan.restrict(temp, &.{}));
    try std.testing.expectError(error.InvalidQuery, plan.restrict(temp, &.{ scope[0], scope[1], scope[1] }));
    const applied = try plan.restrict(temp, &scope);
    try std.testing.expectEqual(3, applied.nodes[1].scan.where.len);
    try std.testing.expectEqual(2, plan.nodes[1].scan.where.len);
}
