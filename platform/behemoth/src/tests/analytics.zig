const std = @import("std");
const db = @import("../root.zig");
const t = std.testing;
const a = t.allocator;
const fields = [_]db.Field{
    .{ .id = 1, .name = "id", .kind = .int }, .{ .id = 2, .name = "ts", .kind = .int }, .{ .id = 3, .name = "level", .kind = .int }, .{ .id = 4, .name = "session", .kind = .text },
};
fn options(layout: db.Table.Layout) db.IndexedTable.Options {
    return .{ .table = .{ .layout = layout, .partition_width = 2, .shards = 3 }, .primary_key = &.{.{ .field = 1 }} };
}
fn i(x: i64) db.Value {
    return .{ .int = x };
}
const s = db.Value{ .text = "same" };
const hot = db.Scope{ .tenant = "a", .module = "logs", .store = "hot" };
const cold = db.Scope{ .tenant = "a", .module = "logs", .store = "cold" };

test "03 logs use closed time bounds and independent conditional counts" {
    var store = db.Store.init(a);
    defer store.deinit();
    var events = try db.IndexedTable.create(&store, options(.column), &fields);
    try events.putBatch(&.{
        .{ .values = &.{ i(1), i(10), i(2), s } }, .{ .values = &.{ i(2), i(20), i(3), s } },
        .{ .values = &.{ i(3), i(20), i(3), s } }, .{ .values = &.{ i(4), i(30), i(1), s } },
    });
    const measures = [_]db.GroupQuery.Measure{ .{ .operation = .count }, .{ .operation = .count, .where = &.{.{ .field = 3, .op = .eq, .value = i(2) }} }, .{ .operation = .count, .where = &.{.{ .field = 3, .op = .eq, .value = i(3) }} } };
    const range = [_]db.IndexedTable.Predicate{ .{ .field = 2, .op = .ge, .value = i(10) }, .{ .field = 2, .op = .le, .value = i(20) } };
    for ([_]bool{ true, false }) |limited| {
        var out = try db.GroupQuery.run(events, a, .{ .where = if (limited) &range else &.{}, .measures = &measures });
        defer out.deinit();
        const m = out.groups[0].measures;
        try t.expectEqual(@as(u64, if (limited) 3 else 4), m[0].count);
        try t.expectEqual(1, m[1].count);
        try t.expectEqual(2, m[2].count);
        if (limited) try t.expectEqual(1, out.scan.groups_pruned);
    }
}

test "04 time buckets, conditional distinct sessions and global distinct" {
    var store = db.Store.init(a);
    defer store.deinit();
    var events = try db.IndexedTable.create(&store, options(.column), &fields);
    try events.putBatch(&.{
        .{ .values = &.{ i(1), i(0), i(1), s } },    .{ .values = &.{ i(2), i(999), i(1), s } },
        .{ .values = &.{ i(3), i(1000), i(1), s } }, .{ .values = &.{ i(4), i(4), i(2), .{ .text = "other" } } },
    });
    const measures = [_]db.GroupQuery.Measure{ .{ .operation = .count }, .{ .operation = .count_distinct, .column = .{ .field = 4 }, .where = &.{.{ .field = 3, .op = .eq, .value = i(1) }} } };
    var out = try db.GroupQuery.run(events, a, .{ .by = &.{.{ .column = .{ .field = 2 }, .transform = .{ .integer_bucket = 1000 } }}, .measures = &measures });
    defer out.deinit();
    try t.expectEqual(2, out.total_groups);
    for (out.groups, [_]u64{ 3, 1 }) |g, n| {
        try t.expectEqual(n, g.measures[0].count);
        try t.expectEqual(1, g.measures[1].count);
    }
    var total = try db.GroupQuery.run(events, a, .{ .measures = &measures });
    defer total.deinit();
    try t.expectEqual(1, total.groups[0].measures[1].count);
}

test "16 archive equal timestamps by stable id, retry and rollback on cold conflict" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var store = db.Store.init(a);
        defer store.deinit();
        var cat = try db.Catalog.create(&store, null);
        var tx = try cat.begin(hot);
        defer tx.deinit();
        var source = try tx.createIndexedTable("events", options(layout), &fields);
        _ = try tx.createKV("receipts", .{});
        try source.putBatch(&.{
            .{ .values = &.{ i(3), i(10), i(2), s } }, .{ .values = &.{ i(2), i(10), i(2), s } }, .{ .values = &.{ i(1), i(10), i(2), s } },
        });
        try tx.stageIndexedTable("events", source);
        _ = try tx.commit();
        var setup = try cat.begin(cold);
        defer setup.deinit();
        _ = try setup.createIndexedTable("events", options(.column), &fields);
        _ = try setup.commit();
        const old = try cat.view(hot);
        var op = db.Archive{ .entity = "events", .receipts = "receipts", .operation_id = "batch", .target_store = "cold", .limit = 2, .id = 1, .timestamp = 2 };
        try t.expectEqual(2, try op.run(&cat, hot));
        const root = cat.snapshot;
        try t.expectEqual(2, try op.run(&cat, hot));
        try t.expectEqual(root, cat.snapshot);
        op.limit = 3;
        try t.expectError(error.Conflict, op.run(&cat, hot));
        const src = try (try cat.view(hot)).indexedTable("events");
        var dst = try (try cat.view(cold)).indexedTable("events");
        for (1..4) |num| {
            const key = [_]db.Value{i(@intCast(num))};
            try t.expect((try (try old.indexedTable("events")).lookupId(&key)) != null);
            try t.expectEqual(num == 3, (try src.lookupId(&key)) != null);
            try t.expectEqual(num != 3, (try dst.lookupId(&key)) != null);
        }
        var conflict = try cat.begin(cold);
        defer conflict.deinit();
        try dst.putBatch(&.{.{ .values = &.{ i(3), i(9), i(4), s } }});
        try conflict.stageIndexedTable("events", dst);
        const before = try conflict.commit();
        op.operation_id = "next";
        try t.expectError(error.UniqueViolation, op.run(&cat, hot));
        try t.expectEqual(before, cat.snapshot);
    }
}

test "same table snapshot runs on 1, 7, 8 and 32 workers including one physical partition" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var store = db.Store.init(a);
        defer store.deinit();
        var table = try db.Table.create(&store, .{ .layout = layout, .partition_width = 1_000_000 }, fields[0..1]);
        const rows = try a.alloc(db.Table.Input, 4096);
        defer a.free(rows);
        for (rows, 0..) |*row, index| row.* = .{ .id = index * 10, .values = &.{i(1)} };
        try table.putBatch(rows);
        const root = table.snapshot;
        for ([_]u32{ 1, 7, 8, 32 }) |workers| {
            const out = try table.summarizeAdaptive(t.io, workers, .{}, &.{}, 1);
            try t.expectEqual(workers, out.workers);
            try t.expectEqual(1, out.stats.partitions);
            try t.expectEqual(rows.len, out.summary.count);
            try t.expectEqual(4096, out.summary.sum.?.int);
            try t.expectEqual(root, table.snapshot);
        }
        const narrow = try table.summarizeAdaptive(t.io, 8, .{ .start = 1010, .end = 1050 }, &.{}, 1);
        try t.expectEqual(4, narrow.summary.count);
        const pruned = try table.summarizeAdaptive(t.io, 8, .{}, &.{.{ .field = 1, .op = .gt, .operand = i(1) }}, 1);
        try t.expectEqual(0, pruned.summary.count);
        if (layout == .column) {
            try t.expectEqual(40, pruned.stats.groups_pruned);
            try t.expectEqual(0, pruned.stats.rows_examined);
        }
    }
}

test "parallel group merge applies distinct, weighted mean, extrema, having and page globally" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var store = db.Store.init(a);
        defer store.deinit();
        var events = try db.IndexedTable.create(&store, options(layout), &fields);
        try events.putBatch(&.{
            .{ .values = &.{ i(1), i(5), i(1), s } },                    .{ .values = &.{ i(2), i(1), i(1), s } },
            .{ .values = &.{ i(3), i(3), i(1), .{ .text = "other" } } }, .{ .values = &.{ i(4), i(9), i(2), s } },
        });
        const query = db.GroupQuery.Query{
            .by = &.{.{ .column = .{ .field = 3 } }},
            .measures = &.{
                .{ .operation = .count_distinct, .column = .{ .field = 4 } },
                .{ .operation = .avg, .column = .{ .field = 2 } },
                .{ .operation = .max, .column = .{ .field = 2 }, .return_field = 1 },
                .{ .operation = .sum, .column = .{ .field = 2 } },
                .{ .operation = .count },
            },
            .having = &.{.{ .measure = 4, .op = .ge, .value = .{ .count = 3 } }},
            .limit = 1,
        };
        var result = try db.GroupQuery.runParallel(events, a, t.io, 3, query);
        defer result.deinit();
        try t.expectEqual(3, result.scan.workers);
        try t.expectEqual(1, result.total_groups);
        const m = result.groups[0].measures;
        try t.expectEqual(2, m[0].count);
        try t.expectEqual(3.0, m[1].avg);
        try t.expectEqual(1, m[2].value.int);
        try t.expectEqual(9, m[3].sum.int);
        try t.expectEqual(3, m[4].count);
    }
}

test "101 column groups on seven shards: weighted cost, metadata reads, narrow half-open window" {
    var store = db.Store.init(a);
    defer store.deinit();
    var table = try db.Table.create(&store, .{ .layout = .column, .partition_width = 200000 }, fields[0..1]);
    var rows: [200]db.Table.Input = undefined;
    for (&rows, 0..) |*row, k| row.* = .{ .id = if (k < 100) k else (k - 99) * 1024, .values = &.{i(1)} };
    try table.putBatch(&rows);
    const levels = try table.summarizeAdaptive(t.io, 7, .{}, &.{}, 1);
    const weighted = try table.summarizeWeighted(t.io, 7, .{}, &.{}, 1);
    try t.expectEqual(101, weighted.jobs);
    try t.expectEqual(7, weighted.workers);
    try t.expectEqual(200, weighted.summary.count);
    try t.expectEqual(levels.summary.count, weighted.summary.count);
    try t.expectEqual(100, weighted.peak_rows);
    try t.expect(weighted.peak_rows < levels.peak_rows);
    try t.expect(weighted.planner_reads > levels.planner_reads);
    const narrow = try table.summarizeWeighted(t.io, 7, .{ .start = 8192, .end = 10240 }, &.{}, 1);
    try t.expectEqual(2, narrow.summary.count);
    try t.expectEqual(2, narrow.jobs);
    try t.expect(narrow.planner_reads < weighted.planner_reads);
}

test "ingestion minute 96+2 groups, equal timestamps and a late event" {
    var store = db.Store.init(a);
    defer store.deinit();
    var table = try db.Table.create(&store, .{ .layout = .column, .partition_width = 96 * 1024, .shards = 7 }, fields[0..2]);
    var rows: [98]db.Table.Input = undefined;
    var values: [98][2]db.Value = undefined;
    for (&rows, &values, 0..) |*row, *v, k| {
        v.* = .{ i(if (k < 96) 59 else 60), i(if (k == 96) 60 else 59) };
        row.* = .{ .id = k * 1024, .values = v };
    }
    try table.putBatch(rows[0..96]);
    const prior = table;
    try table.putBatch(rows[96..]);
    const minute = [_]db.Table.Predicate{ .{ .field = 2, .op = .ge, .operand = i(0) }, .{ .field = 2, .op = .lt, .operand = i(60) } };
    try t.expectEqual(96, (try prior.summarize(.{}, &minute, null)).count);
    const first = try table.summarizeWeighted(t.io, 7, .{ .end = 96 * 1024 }, &.{}, null);
    const second = try table.summarizeWeighted(t.io, 7, .{ .start = 96 * 1024 }, &.{}, null);
    try t.expectEqual(96, first.jobs);
    try t.expectEqual(2, second.jobs);
    try t.expectEqual(97, (try table.summarize(.{}, &minute, null)).count);
    try t.expectEqual(1, (try table.summarize(.{}, &.{.{ .field = 2, .op = .eq, .operand = i(60) }}, null)).count);
}
