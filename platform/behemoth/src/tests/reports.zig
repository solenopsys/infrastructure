const std = @import("std");
const db = @import("../root.zig");
const t = std.testing;
const a = t.allocator;
const scope: db.Scope = .{ .tenant = "org", .module = "analytics", .store = "usage" };
const usage = db.usage;

test "02 Usage report pushes period into right input and counts distinct across functions" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var storage = db.Store.init(a);
        defer storage.deinit();
        var catalog = try db.Catalog.create(&storage, null);
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        const opts = db.Table.Options{ .partition_width = 2, .shards = 3, .layout = layout };
        var links = try tx.createIndexedTable("links", .{ .table = opts }, &.{
            .{ .id = 1, .name = "solution", .kind = .text }, .{ .id = 2, .name = "func", .kind = .text },
        });
        try links.putBatch(&.{
            .{ .values = &.{ .{ .text = "A" }, .{ .text = "f" } } },
            .{ .values = &.{ .{ .text = "A" }, .{ .text = "g" } } },
            .{ .values = &.{ .{ .text = "B" }, .{ .text = "h" } } },
        });
        var events = try tx.createIndexedTable("events", .{ .table = opts, .indexes = &.{.{ .definition = .{ .name = "func", .columns = &.{.{ .field = 1 }} } }} }, &.{
            .{ .id = 1, .name = "func", .kind = .text }, .{ .id = 2, .name = "user", .kind = .text }, .{ .id = 3, .name = "date", .kind = .int },
        });
        try events.putBatch(&.{
            .{ .values = &.{ .{ .text = "f" }, .{ .text = "u" }, .{ .int = 10 } } },
            .{ .values = &.{ .{ .text = "f" }, .{ .text = "u" }, .{ .int = 11 } } },
            .{ .values = &.{ .{ .text = "g" }, .{ .text = "u" }, .{ .int = 13 } } },
            .{ .values = &.{ .{ .text = "g" }, .{ .text = "v" }, .{ .int = 20 } } },
            .{ .values = &.{ .{ .text = "h" }, .{ .text = "x" }, .{ .int = 21 } } },
        });
        try tx.stageIndexedTable("links", links);
        try tx.stageIndexedTable("events", events);
        _ = try tx.commit();
        const wire = try usage.encode(a);
        defer a.free(wire);
        var arena = std.heap.ArenaAllocator.init(a);
        defer arena.deinit();
        const decoded = try db.Report.decode(arena.allocator(), wire);
        const view = try catalog.view(scope);
        var report = try decoded.run(view, a);
        var nodes = [_]db.Report.Node{ usage.nodes[0], usage.nodes[1], usage.nodes[2], usage.nodes[3], usage.nodes[2], usage.nodes[3] };
        nodes[4].join.left = 2;
        nodes[5].aggregate.input = 4;
        const chain = db.Report{ .nodes = &nodes };
        var outputs = try chain.runAll(view, a);
        defer outputs.deinit();
        try t.expectEqual(2, outputs.items.len);
        try t.expectEqual(4, outputs.items[0].groups[0].measures[0].count);
        try t.expectEqual(8, outputs.items[1].groups[0].measures[0].count);
        var shuffled_chain = try chain.runAllWithExchange(view, a, 3);
        defer shuffled_chain.deinit();
        for (outputs.items, shuffled_chain.items) |direct, shuffled| try t.expectEqualDeep(direct.groups, shuffled.groups);
        nodes[4].join.left_fields = &.{4};
        try t.expectError(error.InvalidQuery, chain.runAll(view, a));
        nodes[4].join.left_fields = &.{42};
        try t.expectError(error.UnknownField, chain.runAll(view, a));
        nodes[4].join.left = 4;
        try t.expectError(error.InvalidQuery, chain.runAll(view, a));
        defer report.deinit();
        try t.expectEqual(2, report.groups.len);
        const link = usage.nodes[2].join;
        for ([_]usize{ 1, 2, 7 }) |workers| {
            var exchanged = try db.GroupQuery.runExchange(links, events, a, .{ .kind = link.kind, .left_fields = link.left_fields, .right_index = link.right_index, .right_where = usage.nodes[1].scan.where }, link.fields, usage.nodes[3].aggregate.query, workers);
            defer exchanged.deinit();
            try t.expectEqualDeep(report.groups, exchanged.groups);
        }
        const top = report.groups[0];
        try t.expectEqualStrings("A", top.keys[0].text);
        try t.expectEqual(4, top.measures[0].count);
        try t.expectEqual(2, top.measures[1].count);
        try t.expectEqual(20, top.measures[2].value.int);
        const empty = report.groups[1];
        try t.expectEqualStrings("B", empty.keys[0].text);
        try t.expectEqual(0, empty.measures[0].count);
        try t.expectEqual(0, empty.measures[1].count);
        try t.expectEqual(.null_value, empty.measures[2]);
        const match = struct {
            fn visit(_: ?*anyopaque, _: u64, l: []const db.Value, _: ?u64, r: ?[]const db.Value) db.Error!bool {
                if (!std.mem.eql(u8, l[0].text, "B") or r != null) return error.BadFormat;
                return true;
            }
        };
        const stats = try db.JoinQuery.run(links, events, .{ .kind = .anti, .left_fields = &.{2}, .right_index = "func", .right_where = usage.nodes[1].scan.where, .right_select = &.{} }, null, match.visit);
        try t.expectEqual(1, stats.returned);
    }
}

test "09 concurrent snapshots cannot both publish the same claimed row" {
    var storage = db.Store.init(a);
    defer storage.deinit();
    var catalog = try db.Catalog.create(&storage, null);
    var setup = try catalog.begin(scope);
    defer setup.deinit();
    var targets = try setup.createIndexedTable("targets", .{ .table = .{ .partition_width = 1, .shards = 2 } }, &.{
        .{ .id = 1, .name = "campaign", .kind = .text }, .{ .id = 2, .name = "state", .kind = .text },
        .{ .id = 3, .name = "position", .kind = .int },  .{ .id = 4, .name = "createdAt", .kind = .int },
    });
    try targets.putBatch(&.{
        .{ .values = &.{ .{ .text = "A" }, .{ .text = "planned" }, .{ .int = 1 }, .{ .int = 9 } } },
        .{ .values = &.{ .{ .text = "B" }, .{ .text = "planned" }, .{ .int = 0 }, .{ .int = 1 } } },
        .{ .values = &.{ .{ .text = "A" }, .{ .text = "planned" }, .{ .int = 1 }, .{ .int = 5 } } },
    });
    try setup.stageIndexedTable("targets", targets);
    _ = try setup.commit();
    var first = try catalog.begin(scope);
    defer first.deinit();
    var stale = try catalog.begin(scope);
    defer stale.deinit();
    const request = db.IndexedTable.Query{ .where = &.{ .{ .field = 1, .op = .eq, .value = .{ .text = "A" } }, .{ .field = 2, .op = .eq, .value = .{ .text = "planned" } } }, .order_by = &.{ .{ .field = 3 }, .{ .field = 4 } }, .select = &.{ 4, 2 } };
    const patch = [_]db.IndexedTable.Cell{.{ .field = 2, .value = .{ .text = "claimed" } }};
    for ([_]*db.CatalogTransaction{ &first, &stale }) |tx| {
        var table = try tx.indexedTable("targets");
        var claimed = (try table.patchFirst(a, request, &patch)).?;
        defer claimed.deinit();
        try t.expectEqual(5, claimed.values[0].int);
        try t.expectEqualStrings("claimed", claimed.values[1].text);
        try tx.stageIndexedTable("targets", table);
    }
    _ = try first.commit();
    try t.expectError(error.Conflict, stale.commit());
    var next = try catalog.begin(scope);
    defer next.deinit();
    var table = try next.indexedTable("targets");
    var second = (try table.patchFirst(a, request, &patch)).?;
    defer second.deinit();
    try t.expectEqual(9, second.values[0].int);
    try t.expect(try table.patchFirst(a, request, &patch) == null);
    const before = table.snapshot;
    try t.expectError(error.UnknownField, table.patchFirst(a, .{ .select = &.{99} }, &patch));
    try t.expectEqual(before, table.snapshot);
}

const Table = db.IndexedTable;
const Input = Table.Input;
const V = db.Value;
const F = db.Field;
const text = struct {
    fn make(x: []const u8) V {
        return .{ .text = x };
    }
}.make;
fn n(x: i64) V {
    return .{ .int = x };
}
fn field(comptime id: u32, comptime kind: db.Type) F {
    return .{ .id = id, .name = std.fmt.comptimePrint("f{d}", .{id}), .kind = kind };
}
fn records(store: *db.Store, fields: []const F, rows: []const Input) !Table {
    var table = try Table.create(store, .{ .table = .{ .partition_width = 1, .shards = 3 } }, fields);
    try table.putBatch(rows);
    return table;
}
fn count(table: Table, q: Table.Query) !usize {
    const Visit = struct {
        fn accept(_: ?*anyopaque, _: db.Table.Route, _: u64, _: []const V) db.Error!bool {
            return true;
        }
    };
    return (try table.scan(q, null, Visit.accept)).rows_returned;
}

test "05 sessions merge is independent of arrival order" {
    var store = db.Store.init(a);
    defer store.deinit();
    const x = [_]V{ text("ip"), n(30), n(30), text("human"), text("Hanoi"), n(1) };
    const y = [_]V{ text("ip"), n(10), n(10), text("bot"), text(""), n(1) };
    const rules = [_]Table.MergeRule{
        .{ .field = 2, .operation = .min },           .{ .field = 3, .operation = .max }, .{ .field = 4, .operation = .{ .prefer = &.{ "bot", "human", "unverified" } } },
        .{ .field = 5, .operation = .keep_nonblank }, .{ .field = 6, .operation = .add },
    };
    for ([_]bool{ false, true }) |reverse| {
        var table = try Table.create(&store, .{ .table = .{ .partition_width = 1 }, .primary_key = &.{.{ .field = 1 }} }, &.{ field(1, .text), field(2, .int), field(3, .int), field(4, .text), field(5, .text), field(6, .int) });
        try table.putBatch(&.{.{ .values = if (reverse) &y else &x }});
        try table.putBatch(&.{.{ .values = if (reverse) &x else &y, .rules = &rules }});
        var row = (try table.get(a, .{ .primary = &.{text("ip")} }, null)).?;
        defer row.deinit();
        try t.expectEqual(10, row.values[1].int);
        try t.expectEqual(30, row.values[2].int);
        try t.expectEqualStrings("bot", row.values[3].text);
        try t.expectEqualStrings("Hanoi", row.values[4].text);
        try t.expectEqual(2, row.values[5].int);
    }
}

test "06 GeoLite longest containing prefix respects family and closed boundaries" {
    var store = db.Store.init(a);
    defer store.deinit();
    const table = try records(&store, &.{ field(1, .int), field(2, .int), field(3, .int), field(4, .int) }, &.{
        .{ .values = &.{ n(4), n(0), n(999), n(8) } }, .{ .values = &.{ n(4), n(10), n(19), n(24) } }, .{ .values = &.{ n(6), n(10), n(19), n(64) } },
    });
    for ([_]i64{ 9, 10, 19, 20, 1000 }, [_]?i64{ 8, 24, 24, 8, null }) |ip, expected| {
        var out = try db.GroupQuery.run(table, a, .{ .where = &.{ .{ .field = 1, .op = .eq, .value = n(4) }, .{ .field = 2, .op = .le, .value = n(ip) }, .{ .field = 3, .op = .ge, .value = n(ip) } }, .measures = &.{.{ .operation = .max, .column = .{ .field = 4 } }} });
        defer out.deinit();
        const got = out.groups[0].measures[0];
        if (expected) |e| try t.expectEqual(e, got.value.int) else try t.expectEqual(.null_value, got);
    }
}

test "07 daily metering and unique claims per owner resource day" {
    var store = db.Store.init(a);
    defer store.deinit();
    const fields = [_]F{ field(1, .text), field(2, .text), field(3, .text), field(4, .int) };
    const table = try records(&store, &fields, &.{
        .{ .values = &.{ text("2026-12-15T01"), text("A"), text("cpu"), n(2) } },
        .{ .values = &.{ text("2026-12-15T22"), text("A"), text("cpu"), n(3) } },
        .{ .values = &.{ text("2026-12-15T01"), text("B"), text("cpu"), n(7) } },
        .{ .values = &.{ text("2026-12-16T01"), text("A"), text("cpu"), n(4) } },
    });
    var out = try db.GroupQuery.run(table, a, .{ .by = &.{ .{ .column = .{ .field = 1 }, .transform = .{ .text_prefix = 10 } }, .{ .column = .{ .field = 2 } }, .{ .column = .{ .field = 3 } } }, .measures = &.{.{ .operation = .sum, .column = .{ .field = 4 } }} });
    defer out.deinit();
    try t.expectEqual(3, out.total_groups);
    var billed = try Table.create(&store, .{ .table = .{ .partition_width = 1 }, .primary_key = &.{ .{ .field = 1 }, .{ .field = 2 }, .{ .field = 3 } } }, fields[0..3]);
    for (out.groups, [_]i128{ 5, 7, 4 }) |g, total| {
        try t.expectEqual(total, g.measures[0].sum.int);
        const claim = [_]Input{.{ .values = g.keys, .on_conflict = .fail }};
        try billed.putBatch(&claim);
        try t.expectError(error.UniqueViolation, billed.putBatch(&claim));
    }
}

test "08 all tags via distinct having, any tags and absent tags via filtered joins" {
    var store = db.Store.init(a);
    defer store.deinit();
    const leads = try records(&store, &.{field(1, .int)}, &.{ .{ .values = &.{n(1)} }, .{ .values = &.{n(2)} }, .{ .values = &.{n(3)} } });
    var tags = try Table.create(&store, .{ .table = .{ .partition_width = 2 }, .indexes = &.{.{ .definition = .{ .name = "lead", .columns = &.{.{ .field = 1 }} } }} }, &.{ field(1, .int), field(2, .text) });
    try tags.putBatch(&.{ .{ .values = &.{ n(1), text("a") } }, .{ .values = &.{ n(1), text("b") } }, .{ .values = &.{ n(1), text("c") } }, .{ .values = &.{ n(2), text("a") } }, .{ .values = &.{ n(2), text("a") } } });
    var q = db.JoinQuery.Query{ .left_fields = &.{1}, .right_index = "lead", .right_where = &.{.{ .field = 2, .op = .in, .values = &.{ text("a"), text("b") } }} };
    var all = try db.GroupQuery.runJoin(leads, tags, a, q, &.{ .{ .id = 1, .source = .{ .left = 1 } }, .{ .id = 2, .source = .{ .right = 2 } } }, .{ .by = &.{.{ .column = .{ .field = 1 } }}, .measures = &.{.{ .operation = .count_distinct, .column = .{ .field = 2 } }}, .having = &.{.{ .measure = 0, .op = .eq, .value = .{ .count = 2 } }} });
    for ([_]usize{ 1, 2, 7 }) |workers| {
        var shuffled = try db.GroupQuery.runExchange(leads, tags, a, q, &.{ .{ .id = 1, .source = .{ .left = 1 } }, .{ .id = 2, .source = .{ .right = 2 } } }, .{ .by = &.{.{ .column = .{ .field = 1 } }}, .measures = &.{.{ .operation = .count_distinct, .column = .{ .field = 2 } }}, .having = &.{.{ .measure = 0, .op = .eq, .value = .{ .count = 2 } }} }, workers);
        defer shuffled.deinit();
        try t.expectEqualDeep(all.groups, shuffled.groups);
        var variant = q;
        variant.kind = .semi;
        var any_match = try db.GroupQuery.runExchange(leads, tags, a, variant, &.{}, .{ .measures = &.{.{ .operation = .count }} }, workers);
        defer any_match.deinit();
        try t.expectEqual(2, any_match.groups[0].measures[0].count);
        variant.kind = .anti;
        variant.right_where = &.{};
        var absent = try db.GroupQuery.runExchange(leads, tags, a, variant, &.{.{ .id = 1, .source = .{ .left = 1 } }}, .{ .by = &.{.{ .column = .{ .field = 1 } }}, .measures = &.{} }, workers);
        defer absent.deinit();
        try t.expectEqual(1, absent.groups.len);
        try t.expectEqual(3, absent.groups[0].keys[0].int);
    }
    defer all.deinit();
    try t.expectEqual(1, all.groups.len);
    try t.expectEqual(1, all.groups[0].keys[0].int);
    q.kind = .semi;
    var any = try db.GroupQuery.runJoin(leads, tags, a, q, &.{}, .{ .measures = &.{.{ .operation = .count }} });
    defer any.deinit();
    try t.expectEqual(2, any.groups[0].measures[0].count);
    q.kind = .anti;
    q.right_where = &.{};
    var none = try db.GroupQuery.runJoin(leads, tags, a, q, &.{.{ .id = 1, .source = .{ .left = 1 } }}, .{ .by = &.{.{ .column = .{ .field = 1 } }}, .measures = &.{} });
    defer none.deinit();
    try t.expectEqual(1, none.groups.len);
    try t.expectEqual(3, none.groups[0].keys[0].int);
}

test "10 mailing first and last associated payload by normalized address" {
    var store = db.Store.init(a);
    defer store.deinit();
    const table = try records(&store, &.{ field(1, .text), field(2, .int), field(3, .text) }, &.{
        .{ .values = &.{ text("A@B"), n(11), text("later") } }, .{ .values = &.{ text("a@b"), n(2), text("early") } },
    });
    var out = try db.GroupQuery.run(table, a, .{ .by = &.{.{ .column = .{ .field = 1, .collation = .ascii_nocase } }}, .measures = &.{ .{ .operation = .min, .column = .{ .field = 2 }, .return_field = 3 }, .{ .operation = .max, .column = .{ .field = 2 }, .return_field = 3 } } });
    defer out.deinit();
    try t.expectEqual(1, out.total_groups);
    try t.expectEqualStrings("early", out.groups[0].measures[0].value.text);
    try t.expectEqualStrings("later", out.groups[0].measures[1].value.text);
}

test "11 nullable sum, nested absence and case-insensitive classification" {
    var store = db.Store.init(a);
    defer store.deinit();
    var key = field(1, .text);
    key.nullable = true;
    var items = field(2, .int);
    items.nullable = true;
    const table = try records(&store, &.{ key, items }, &.{
        .{ .values = &.{ .null_value, n(4) } }, .{ .values = &.{ text(""), .null_value } }, .{ .values = &.{ text("Error42"), .null_value } }, .{ .values = &.{ text("img"), .null_value } },
    });
    const missing = Table.Filter{ .any = &.{ .{ .predicate = .{ .field = 1, .op = .is_null } }, .{ .predicate = .{ .field = 1, .op = .eq, .value = text("") } } } };
    const failed = Table.Filter{ .predicate = .{ .field = 1, .op = .prefix, .collation = .ascii_nocase, .value = text("error") } };
    try t.expectEqual(2, try count(table, .{ .filter = missing }));
    try t.expectEqual(1, try count(table, .{ .filter = failed }));
    try t.expectEqual(1, try count(table, .{ .filter = .{ .all = &.{ .{ .negate = &missing }, .{ .negate = &failed } } } }));
    var result = try db.GroupQuery.run(table, a, .{ .filter = missing, .measures = &.{ .{ .operation = .count }, .{ .operation = .sum, .column = .{ .field = 2 } } } });
    defer result.deinit();
    try t.expectEqual(2, result.groups[0].measures[0].count);
    try t.expectEqual(4, result.groups[0].measures[1].sum.int);
}

test "12 Geo self join counts children and exact coordinates exclude near misses" {
    var store = db.Store.init(a);
    defer store.deinit();
    var geo = try Table.create(&store, .{ .table = .{ .partition_width = 1, .shards = 2 }, .primary_key = &.{.{ .field = 1 }} }, &.{ field(1, .int), field(2, .int), field(3, .int), field(4, .int) });
    try geo.putBatch(&.{
        .{ .values = &.{ n(1), n(0), n(0), n(0) } },   .{ .values = &.{ n(2), n(1), n(0), n(0) } },
        .{ .values = &.{ n(3), n(2), n(10), n(22) } }, .{ .values = &.{ n(4), n(2), n(20), n(25) } },
    });
    var regions = try db.GroupQuery.runJoin(geo, geo, a, .{ .left_fields = &.{2}, .left = .{ .where = &.{.{ .field = 1, .op = .ge, .value = n(3) }} } }, &.{ .{ .id = 1, .source = .{ .right = 1 } }, .{ .id = 2, .source = .{ .right = 2 } } }, .{ .by = &.{ .{ .column = .{ .field = 1 } }, .{ .column = .{ .field = 2 } } }, .measures = &.{.{ .operation = .count }} });
    defer regions.deinit();
    try t.expectEqual(1, regions.groups.len);
    try t.expectEqual(2, regions.groups[0].measures[0].count);
    try t.expectEqual(1, regions.groups[0].keys[1].int);
    try t.expectEqual(0, try count(geo, .{ .where = &.{ .{ .field = 3, .op = .eq, .value = n(10) }, .{ .field = 4, .op = .eq, .value = n(23) } } }));
    try t.expectEqual(1, try count(geo, .{ .where = &.{.{ .field = 1, .op = .gt, .value = n(3) }}, .limit = 1 }));
}

test "13 votes and cached counter roll back and publish as one catalog root" {
    var store = db.Store.init(a);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    var setup = try catalog.begin(scope);
    defer setup.deinit();
    const opts = db.Table.Options{ .partition_width = 1, .shards = 2 };
    var tickets = try setup.createIndexedTable("tickets", .{ .table = opts, .primary_key = &.{.{ .field = 1 }} }, &.{ field(1, .int), field(2, .int) });
    _ = try setup.createIndexedTable("votes", .{ .table = opts, .primary_key = &.{ .{ .field = 1 }, .{ .field = 2 } } }, &.{ field(1, .int), field(2, .int) });
    try tickets.putBatch(&.{.{ .values = &.{ n(1), n(0) } }});
    try setup.stageIndexedTable("tickets", tickets);
    _ = try setup.commit();
    for (0..3) |i| {
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        var votes = try tx.indexedTable("votes");
        const vote = [_]V{ n(1), n(42) };
        if (i < 2) {
            try votes.putBatch(&.{.{ .values = &vote, .on_conflict = .fail }});
            try t.expectError(error.UniqueViolation, votes.putBatch(&.{.{ .values = &vote, .on_conflict = .fail }}));
        } else try votes.applyBatch(&.{.{ .delete = .{ .primary = &vote } }}, null);
        try tx.stageIndexedTable("votes", votes);
        if (i == 0) {
            tx.rollback();
        } else {
            var current = try tx.indexedTable("tickets");
            try current.putBatch(&.{.{ .values = &.{ n(1), n(if (i == 1) 1 else -1) }, .rules = &.{.{ .field = 2, .operation = .add }} }});
            try tx.stageIndexedTable("tickets", current);
            _ = try tx.commit();
        }
        const view = try catalog.view(scope);
        const total = try count(try view.indexedTable("votes"), .{});
        var ticket = (try (try view.indexedTable("tickets")).get(a, .{ .primary = &.{n(1)} }, null)).?;
        defer ticket.deinit();
        try t.expectEqual(@as(usize, @intFromBool(i == 1)), total);
        try t.expectEqual(@as(i64, @intCast(total)), ticket.values[1].int);
    }
}

test "17 and 18 scoped aggregate includes all partitions and excludes hidden entries" {
    var store = db.Store.init(a);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    var tx = try catalog.begin(scope);
    defer tx.deinit();
    var entries = try tx.createIndexedTable("entries", .{ .table = .{ .partition_width = 1, .shards = 2 } }, &.{ field(1, .text), field(2, .int), field(3, .int) });
    try entries.putBatch(&.{
        .{ .values = &.{ text("own"), n(5), n(10) } }, .{ .values = &.{ text("own"), n(1), n(15) } }, .{ .values = &.{ text("own"), n(3), n(0) } }, .{ .values = &.{ text("other"), n(1), n(90) } },
    });
    try tx.stageIndexedTable("entries", entries);
    _ = try tx.commit();
    const view = try catalog.view(scope);
    for ([_][]const u8{ "own", "empty" }, 0..) |owner, i| {
        const report = db.Report{ .nodes = &.{ .{ .scan = .{ .name = "entries", .where = &.{.{ .field = 1, .op = .eq, .value = text(owner) }} } }, .{ .aggregate = .{ .input = 0, .query = .{ .measures = &.{ .{ .operation = .avg, .column = .{ .field = 2 } }, .{ .operation = .sum, .column = .{ .field = 3 } } } } } } } };
        var result = try report.run(view, a);
        defer result.deinit();
        const measures = result.groups[0].measures;
        if (i == 0) {
            try t.expectEqual(3.0, measures[0].avg);
            try t.expectEqual(25, measures[1].sum.int);
        } else {
            try t.expectEqual(.null_value, measures[0]);
            try t.expectEqual(.null_value, measures[1]);
        }
    }
}

test "01 page and total share mandatory visibility and status filters" {
    var store = db.Store.init(a);
    defer store.deinit();
    const orders = try records(&store, &.{ field(1, .text), field(2, .text), field(3, .int) }, &.{
        .{ .values = &.{ text("mine"), text("open"), n(2) } },   .{ .values = &.{ text("hidden"), text("open"), n(3) } },
        .{ .values = &.{ text("mine"), text("closed"), n(4) } }, .{ .values = &.{ text("mine"), text("open"), n(1) } },
    });
    const Capture = struct {
        fn read(ptr: ?*anyopaque, _: db.Table.Route, _: u64, row: []const V) db.Error!bool {
            const id: *i64 = @ptrCast(@alignCast(ptr.?));
            id.* = row[0].int;
            return true;
        }
    };
    for (0..3) |page| {
        var id: i64 = -1;
        const stats = try orders.scan(.{
            .where = &.{ .{ .field = 1, .op = .eq, .value = text("mine") }, .{ .field = 2, .op = .eq, .value = text("open") } },
            .order_by = &.{.{ .field = 3 }},
            .select = &.{3},
            .offset = page,
            .limit = 1,
            .total_count = true,
        }, &id, Capture.read);
        try t.expectEqual(2, stats.matched);
        try t.expectEqual(([_]i64{ 1, 2, -1 })[page], id);
    }
}

test "10 left join preserves unopened messages and first opening per message" {
    var store = db.Store.init(a);
    defer store.deinit();
    const mails = try records(&store, &.{field(1, .int)}, &.{ .{ .values = &.{n(1)} }, .{ .values = &.{n(2)} } });
    var opens = try Table.create(&store, .{ .table = .{ .partition_width = 1 }, .indexes = &.{.{ .definition = .{ .name = "mail", .columns = &.{.{ .field = 1 }} } }} }, &.{ field(1, .int), field(2, .int) });
    try opens.putBatch(&.{ .{ .values = &.{ n(1), n(11) } }, .{ .values = &.{ n(1), n(3) } } });
    var report = try db.GroupQuery.runJoin(mails, opens, a, .{ .kind = .left, .left_fields = &.{1}, .right_index = "mail" }, &.{ .{ .id = 1, .source = .{ .left = 1 } }, .{ .id = 2, .source = .{ .right = 2 } } }, .{
        .by = &.{.{ .column = .{ .field = 1 } }},
        .measures = &.{.{ .operation = .min, .column = .{ .field = 2 } }},
    });
    defer report.deinit();
    try t.expectEqual(2, report.total_groups);
    try t.expectEqual(3, report.groups[0].measures[0].value.int);
    try t.expectEqual(.null_value, report.groups[1].measures[0]);
}

test "18 invoice reference, lines and billed entry uniqueness share a commit" {
    var store = db.Store.init(a);
    defer store.deinit();
    var cat = try db.Catalog.create(&store, null);
    var tx = try cat.begin(scope);
    defer tx.deinit();
    const opts = db.Table.Options{ .partition_width = 1, .shards = 2 };
    var lines = try tx.createIndexedTable("lines", .{ .table = opts, .primary_key = &.{.{ .field = 1 }} }, &.{ field(1, .int), field(2, .text), field(3, .int) });
    try lines.putBatch(&.{ .{ .values = &.{ n(1), text("invoice"), n(10) } }, .{ .values = &.{ n(2), text("invoice"), n(15) } } });
    var total = try db.GroupQuery.run(lines, a, .{ .where = &.{.{ .field = 2, .op = .eq, .value = text("invoice") }}, .measures = &.{.{ .operation = .sum, .column = .{ .field = 3 } }} });
    defer total.deinit();
    var invoices = try tx.createIndexedTable("invoices", .{ .table = opts, .primary_key = &.{.{ .field = 1 }} }, &.{ field(1, .text), field(2, .text), field(3, .int) });
    try invoices.putBatch(&.{.{ .values = &.{ text("provider-ref"), text("invoice"), n(@intCast(total.groups[0].measures[0].sum.int)) } }});
    try tx.stageIndexedTable("lines", lines);
    try tx.stageIndexedTable("invoices", invoices);
    _ = try tx.commit();
    const view = try cat.view(scope);
    var row = (try (try view.indexedTable("invoices")).get(a, .{ .primary = &.{text("provider-ref")} }, null)).?;
    defer row.deinit();
    try t.expectEqual(25, row.values[2].int);
    var persisted = try view.indexedTable("lines");
    for (1..3) |id| try t.expectError(error.UniqueViolation, persisted.putBatch(&.{.{ .values = &.{ n(@intCast(id)), text("another"), n(1) }, .on_conflict = .fail }}));
}

test "bounded sort, exact distinct and hash exchange fail closed then run against temporary pages" {
    var source = db.Store.init(a);
    defer source.deinit();
    const opts = db.Table.Options{ .partition_width = 16, .shards = 3 };
    var table = try Table.create(&source, .{ .table = opts, .indexes = &.{.{ .definition = .{ .name = "id", .columns = &.{.{ .field = 1 }} } }} }, &.{field(1, .int)});
    var rows: [128]Input = undefined;
    var cells: [128][1]V = undefined;
    for (&rows, &cells, 0..) |*row, *cell, index| {
        cell.* = .{n(@intCast(index % 64))};
        row.* = .{ .values = cell };
    }
    try table.putBatch(&rows);
    var pool = db.Budget.Pool{ .parent = a, .limit = 8192 };
    const bounded = pool.allocator();
    var store = db.Store.borrowMemory(&source, bounded);
    defer store.deinit();
    table.store = &store;
    const sort = Table.Query{ .order_by = &.{.{ .field = 1, .direction = .desc }}, .distinct = true };
    const q = db.GroupQuery.Query{ .measures = &.{.{ .operation = .count_distinct, .column = .{ .field = 1 } }} };
    const link = db.JoinQuery.Query{ .left_fields = &.{1}, .right_index = "id" };
    const select = [_]db.GroupQuery.JoinedField{.{ .id = 1, .source = .{ .left = 1 } }};
    try t.expectError(error.OutOfMemory, count(table, sort));
    try t.expectError(error.OutOfMemory, db.GroupQuery.run(table, bounded, q));
    try t.expectError(error.OutOfMemory, db.GroupQuery.runExchange(table, table, bounded, link, &select, q, 7));
    try t.expectEqual(0, pool.live);
    var dir = t.tmpDir(.{});
    defer dir.cleanup();
    var spill = try db.Budget.Spill.open(t.io, dir.dir, "work", 1024);
    defer spill.deinit();
    pool.spill = &spill;
    try t.expectEqual(64, try count(table, sort));
    {
        var agg = try db.GroupQuery.run(table, bounded, q);
        defer agg.deinit();
        try t.expectEqual(64, agg.groups[0].measures[0].count);
        var shuffled = try db.GroupQuery.runExchange(table, table, bounded, link, &select, q, 7);
        defer shuffled.deinit();
        try t.expectEqualDeep(agg.groups, shuffled.groups);
    }
    try t.expectEqual(0, pool.live);
    try t.expectEqual(0, spill.live);
    try t.expect(pool.peak <= 8192 and spill.peak > 0);
}
