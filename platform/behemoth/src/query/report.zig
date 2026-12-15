//! Versioned, topologically ordered read plan. References are indexes into nodes.
//! A report reads one catalog view, including both sides of a join.
const std = @import("std");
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
            .scan => |source| if (source.name.len == 0) return error.InvalidName,
            .join => |link| {
                if (link.left >= i or link.right >= i or self.nodes[link.left] != .scan or self.nodes[link.right] != .scan or link.left_fields.len == 0) return error.InvalidQuery;
                // v1 accepts either one source used twice or two distinct sources.
                const inputs: usize = if (link.left == link.right) 1 else 2;
                if (i != inputs or i + 2 != self.nodes.len) return error.InvalidQuery;
            },
            .aggregate => |a| {
                if (i == 0 or i + 1 != self.nodes.len or a.input != i - 1 or a.query.where.len != 0 or a.query.any_of.len != 0) return error.InvalidQuery;
                if (self.nodes[a.input] == .scan and i != 1) return error.InvalidQuery;
            },
        };
    }

    pub fn run(self: Report, view: View, allocator: std.mem.Allocator) Error!group.Result {
        try self.validate();
        const a = self.nodes[self.nodes.len - 1].aggregate;
        switch (self.nodes[a.input]) {
            .scan => |src| {
                var q = a.query;
                q.where = src.where;
                return group.run(try view.indexedTable(src.name), allocator, q);
            },
            .join => |link| {
                const l = self.nodes[link.left].scan;
                const r = self.nodes[link.right].scan;
                return group.runJoin(try view.indexedTable(l.name), try view.indexedTable(r.name), allocator, .{
                    .kind = link.kind,
                    .left = .{ .where = l.where },
                    .left_fields = link.left_fields,
                    .right_index = link.right_index,
                    .right_where = r.where,
                }, link.fields, a.query);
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
