const std = @import("std");
const db = @import("../root.zig");
const Allocator = std.mem.Allocator;
const Value = db.Value;

const fields = [_]db.Field{
    .{ .id = 1, .name = "outreachId", .kind = .text },
    .{ .id = 2, .name = "id", .kind = .text },
    .{ .id = 3, .name = "status", .kind = .text, .default = .{ .text = "planned" } },
    .{ .id = 4, .name = "position", .kind = .int },
    .{ .id = 5, .name = "payload", .kind = .text, .nullable = true },
    .{ .id = 6, .name = "weight", .kind = .float, .nullable = true },
};
const options: db.IndexedTable.Options = .{
    .table = .{ .partition_width = 2, .shards = 3 },
    .primary_key = &.{ .{ .field = 1 }, .{ .field = 2 } },
    .indexes = &.{
        .{ .definition = .{
            .name = "outreach_status_position",
            .columns = &.{ .{ .field = 1 }, .{ .field = 3 }, .{ .field = 4, .direction = .desc } },
        } },
        .{ .definition = .{
            .name = "company_lead",
            .columns = &.{
                .{ .field = 5, .json_path = "outreach.companyName", .collation = .ascii_nocase },
                .{ .field = 5, .json_path = "lead.id" },
            },
            .unique = true,
            .where_not_null = &.{5},
        } },
    },
};
const first = [_]Value{
    .{ .text = "spring" },                                                                    .{ .text = "one" }, .{ .text = "planned" }, .{ .int = 2 },
    .{ .text = "{\"outreach\":{\"companyName\":\"Company\"},\"lead\":{\"id\":\"lead-A\"}}" }, .{ .float = 2.5 },
};
const second = [_]Value{
    .{ .text = "spring" }, .{ .text = "two" }, .{ .text = "planned" }, .{ .int = 5 }, .null_value, .{ .float = 7.5 },
};
const third = [_]Value{
    .{ .text = "spring" }, .{ .text = "three" }, .{ .text = "planned" }, .{ .int = 4 }, .null_value, .null_value,
};
const fourth = [_]Value{
    .{ .text = "autumn" }, .{ .text = "one" }, .{ .text = "sent" }, .{ .int = 3 }, .null_value, .null_value,
};

const Capture = struct {
    rows: [16]i64 = undefined,
    count: usize = 0,

    fn add(raw: ?*anyopaque, _: db.Table.Route, _: u64, row: []const Value) db.Error!bool {
        const self: *Capture = @ptrCast(@alignCast(raw.?));
        self.rows[self.count] = if (row[0] == .null_value) -1 else row[0].int;
        self.count += 1;
        return true;
    }
};

test "Club outreach and Converged orders use COW composite keys, expression indexes and ordered pages" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var store = db.Store.init(std.testing.allocator);
        defer store.deinit();
        var config = options;
        config.table.layout = layout;
        var catalog = try db.Catalog.create(&store, null);
        const scope: db.Scope = .{ .tenant = "club", .module = "sales", .store = "outreach" };
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        var table = try tx.createIndexedTable("targets", config, &fields);
        try table.putBatch(&.{ .{ .values = &first }, .{ .values = &second }, .{ .values = &third }, .{ .values = &fourth } });
        try tx.stageIndexedTable("targets", table);
        _ = try tx.commit();
        const old = try (try catalog.view(scope)).indexedTable("targets");
        try std.testing.expectEqual(@as(?u64, 1), try old.lookupId(&.{ .{ .text = "spring" }, .{ .text = "one" } }));
        var captured: Capture = .{};
        const stats = try old.scan(.{
            .where = &.{
                .{ .field = 1, .op = .eq, .value = .{ .text = "spring" } },
                .{ .field = 3, .op = .eq, .value = .{ .text = "planned" } },
                .{ .field = 4, .op = .ge, .value = .{ .int = 4 } },
                .{ .field = 4, .op = .lt, .value = .{ .int = 6 } },
            },
            .select = &.{4},
            .order_by = &.{.{ .field = 4, .direction = .desc }},
            .offset = 1,
            .limit = 1,
            .total_count = true,
        }, &captured, Capture.add);
        try std.testing.expect(stats.used_index);
        try std.testing.expectEqual(@as(usize, 2), stats.index_entries);
        try std.testing.expectEqual(@as(usize, 2), stats.matched);
        try std.testing.expectEqualSlices(i64, &.{4}, captured.rows[0..captured.count]);

        captured = .{};
        const reverse = try old.scan(.{
            .where = &.{
                .{ .field = 1, .op = .eq, .value = .{ .text = "spring" } },
                .{ .field = 3, .op = .eq, .value = .{ .text = "planned" } },
                .{ .field = 4, .op = .ge, .value = .{ .int = 4 } },
            },
            .select = &.{4},
            .order_by = &.{.{ .field = 4 }},
        }, &captured, Capture.add);
        try std.testing.expect(reverse.used_index);
        try std.testing.expectEqual(@as(usize, 0), reverse.sort_buffer_peak);
        try std.testing.expectEqualSlices(i64, &.{ 4, 5 }, captured.rows[0..captured.count]);

        var conflicting = second;
        conflicting[4] = .{ .text = "{\"outreach\":{\"companyName\":\"COMPANY\"},\"lead\":{\"id\":\"lead-A\"}}" };
        const old_snapshot = table.snapshot;
        try std.testing.expectError(error.UniqueViolation, table.putBatch(&.{.{ .values = &conflicting }}));
        try std.testing.expectEqual(old_snapshot, table.snapshot);
        try std.testing.expectError(error.UniqueViolation, table.putBatch(&.{.{ .values = &first, .on_conflict = .fail }}));

        // Moving a unique value to another row in the same batch is valid.
        try table.applyBatch(&.{
            .{ .delete = .{ .primary = &.{ .{ .text = "spring" }, .{ .text = "one" } } } },
            .{ .put = .{ .values = &conflicting } },
        }, null);
        try std.testing.expectEqual(@as(?u64, null), try table.lookupId(&.{ .{ .text = "spring" }, .{ .text = "one" } }));
        try std.testing.expectEqual(@as(?u64, 1), try old.lookupId(&.{ .{ .text = "spring" }, .{ .text = "one" } }));
        captured = .{};
        _ = try table.scan(.{
            .where = &.{.{ .field = 5, .op = .eq, .value = .{ .text = "company" }, .collation = .ascii_nocase, .json_path = "outreach.companyName" }},
            .select = &.{4},
        }, &captured, Capture.add);
        try std.testing.expectEqualSlices(i64, &.{5}, captured.rows[0..captured.count]);

        const new_fields = fields ++ [_]db.Field{.{ .id = 7, .name = "attempts", .kind = .int, .default = .{ .int = 11 } }};
        try table.alterSchema(&new_fields);
        try table.addIndex(.{ .definition = .{ .name = "attempts", .columns = &.{.{ .field = 7 }} } });
        const new_values = try table.materialize(std.testing.allocator, &.{
            .{ .field = 1, .value = .{ .text = "summer" } },
            .{ .field = 2, .value = .{ .text = "new" } },
            .{ .field = 4, .value = .{ .int = 6 } },
        });
        defer {
            for (new_values) |value| if (value == .text) std.testing.allocator.free(value.text);
            std.testing.allocator.free(new_values);
        }
        try table.putBatch(&.{.{ .values = new_values }});
        captured = .{};
        const backfill = try table.scan(.{
            .where = &.{.{ .field = 7, .op = .eq, .value = .{ .int = 11 } }},
            .select = &.{4},
        }, &captured, Capture.add);
        try std.testing.expect(backfill.used_index);
        try std.testing.expectEqualSlices(i64, &.{ 5, 4, 3, 6 }, captured.rows[0..captured.count]);
        try table.dropIndex("attempts");

        var groups = try db.GroupQuery.run(table, std.testing.allocator, .{
            .where = &.{.{ .field = 3, .op = .in, .values = &.{ .{ .text = "planned" }, .{ .text = "sent" } } }},
            .any_of = &.{
                &.{.{ .field = 1, .op = .like, .value = .{ .text = "SPR%" } }},
                &.{.{ .field = 1, .op = .prefix, .value = .{ .text = "aut" } }},
            },
            .by = &.{.{ .column = .{ .field = 3 } }},
            .measures = &.{
                .{ .operation = .count },
                .{ .operation = .count_distinct, .column = .{ .field = 3 } },
                .{ .operation = .sum, .column = .{ .field = 4 } },
                .{ .operation = .max, .column = .{ .field = 4 } },
                .{ .operation = .avg, .column = .{ .field = 6 } },
            },
        });
        defer groups.deinit();
        try std.testing.expectEqual(@as(usize, 2), groups.total_groups);
        const planned = groups.groups[0];
        try std.testing.expectEqualStrings("planned", planned.keys[0].text);
        try std.testing.expectEqual(@as(u64, 2), planned.measures[0].count);
        try std.testing.expectEqual(@as(u64, 1), planned.measures[1].count);
        try std.testing.expectEqual(@as(i128, 9), planned.measures[2].sum.int);
        try std.testing.expectEqual(@as(i64, 5), planned.measures[3].value.int);
        try std.testing.expectEqual(@as(f64, 7.5), planned.measures[4].avg);
        try std.testing.expectEqual(.null_value, groups.groups[1].measures[4]);
    }
}

test "indexed IN, bounded ordering, sparse patches and Club lead-tag joins" {
    var store = db.Store.init(std.testing.allocator);
    defer store.deinit();
    var leads = try db.IndexedTable.create(&store, .{
        .table = .{ .partition_width = 2, .shards = 3, .layout = .column },
        .primary_key = &.{.{ .field = 1 }},
    }, &.{
        .{ .id = 1, .name = "id", .kind = .text },
        .{ .id = 2, .name = "score", .kind = .int },
    });
    try leads.putBatch(&.{
        .{ .values = &.{ .{ .text = "a" }, .{ .int = 17 } } },
        .{ .values = &.{ .{ .text = "b" }, .{ .int = 12 } } },
        .{ .values = &.{ .{ .text = "c" }, .{ .int = 15 } } },
        .{ .values = &.{ .{ .text = "d" }, .{ .int = 9 } } },
    });
    try leads.applyBatch(&.{.{ .patch = .{
        .key = .{ .primary = &.{.{ .text = "a" }} },
        .cells = &.{.{ .field = 2, .value = .{ .int = 1 } }},
    } }}, null);

    var capture: Capture = .{};
    const page = try leads.scan(.{
        .where = &.{.{ .field = 1, .op = .in, .values = &.{ .{ .text = "d" }, .{ .text = "a" }, .{ .text = "d" }, .null_value } }},
        .order_by = &.{.{ .field = 2, .direction = .desc }},
        .select = &.{2},
        .limit = 1,
        .total_count = true,
    }, &capture, Capture.add);
    try std.testing.expect(page.used_index);
    try std.testing.expectEqual(@as(usize, 2), page.index_entries);
    try std.testing.expectEqual(@as(usize, 2), page.matched);
    try std.testing.expectEqual(@as(usize, 1), page.sort_buffer_peak);
    try std.testing.expectEqualSlices(i64, &.{9}, capture.rows[0..capture.count]);

    var tags = try db.IndexedTable.create(&store, .{
        .table = .{ .partition_width = 1, .shards = 3 },
        .indexes = &.{.{ .definition = .{
            .name = "lead_tag",
            .columns = &.{ .{ .field = 1 }, .{ .field = 2 } },
            .unique = true,
        } }},
    }, &.{
        .{ .id = 1, .name = "leadId", .kind = .text },
        .{ .id = 2, .name = "tagId", .kind = .text },
    });
    const tag = [_]Value{ .{ .text = "a" }, .{ .text = "vip" } };
    try tags.putBatch(&.{
        .{ .values = &tag, .conflict_index = "lead_tag" },
        .{ .values = &tag, .conflict_index = "lead_tag", .on_conflict = .ignore },
        .{ .values = &.{ .{ .text = "a" }, .{ .text = "new" } } },
        .{ .values = &.{ .{ .text = "c" }, .{ .text = "new" } } },
    });
    try tags.putBatch(&.{.{ .values = &tag, .conflict_index = "lead_tag", .on_conflict = .ignore }});
    const Verify = struct {
        matched: usize = 0,
        unmatched: usize = 0,
        fn visit(ptr: ?*anyopaque, _: u64, left: []const Value, right_id: ?u64, right: ?[]const Value) db.Error!bool {
            const self: *@This() = @ptrCast(@alignCast(ptr.?));
            if (right_id != null) {
                if (right.?[0] != .text or left[0].text.len != 1) return error.BadFormat;
                self.matched += 1;
            } else self.unmatched += 1;
            return true;
        }
    };
    var joined: Verify = .{};
    const stats = try db.JoinQuery.run(leads, tags, .{
        .kind = .left,
        .left = .{ .select = &.{1} },
        .left_fields = &.{1},
        .right_index = "lead_tag",
        .right_select = &.{2},
    }, &joined, Verify.visit);
    try std.testing.expectEqual(@as(usize, 4), stats.probes);
    try std.testing.expectEqual(@as(usize, 3), joined.matched);
    try std.testing.expectEqual(@as(usize, 2), joined.unmatched);

    try tags.applyBatch(&.{.{ .delete = .{ .internal = 1 } }}, null);
    try std.testing.expectEqual(@as(?u64, null), try tags.lookupId(&.{.{ .uint = 1 }}));

    const prior = leads;
    try std.testing.expectEqual(@as(usize, 2), try leads.updateWhere(.{
        .where = &.{.{ .field = 2, .op = .gt, .value = .{ .int = 10 } }},
    }, &.{.{ .field = 2, .value = .{ .int = 8 } }}));
    const Merge = struct {
        fn apply(_: ?*anyopaque, old: []const Value, incoming: []const Value, merged: []Value) db.Error!void {
            merged[1] = .{ .int = @max(old[1].int, incoming[1].int) };
        }
    };
    try leads.putBatch(&.{.{ .values = &.{ .{ .text = "b" }, .{ .int = 9 } }, .merge = .{ .apply = Merge.apply } }});
    var old_row = (try prior.get(std.testing.allocator, .{ .primary = &.{.{ .text = "b" }} }, &.{2})).?;
    defer old_row.deinit();
    try std.testing.expectEqual(@as(i64, 12), old_row.values[0].int);
    const request: db.IndexedTable.Query = .{ .where = &.{.{ .field = 2, .op = .eq, .value = .{ .int = 9 } }} };
    try std.testing.expectEqual(@as(usize, 2), try leads.deleteWhere(request));

    var remaining = try db.GroupQuery.run(leads, std.testing.allocator, .{
        .by = &.{.{ .column = .{ .field = 2 }, .transform = .{ .integer_bucket = 10 } }},
        .measures = &.{
            .{ .operation = .count },
            .{ .operation = .count, .where = &.{.{ .field = 2, .op = .gt, .value = .{ .int = 3 } }} },
        },
        .having = &.{.{ .measure = 1, .op = .eq, .value = .{ .count = 1 } }},
        .order_by = &.{.{ .target = .{ .measure = 0 }, .direction = .desc }},
    });
    defer remaining.deinit();
    try std.testing.expectEqual(@as(usize, 1), remaining.total_groups);
    try std.testing.expectEqual(@as(u64, 2), remaining.groups[0].measures[0].count);
    try std.testing.expectEqual(@as(u64, 1), remaining.groups[0].measures[1].count);
}
