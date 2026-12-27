const std = @import("std");
const db = @import("behemoth");

const rows = 1_000_000;
const batch_size = 20_000;
const visits = 25;
const skip = 7;

pub fn main(init: std.process.Init) !void {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var store = db.Store.init(init.gpa);
        defer store.deinit();
        try exercise(&store, init.io, layout, "RAM");
    }
}

pub fn exercise(store: *db.Store, io: std.Io, layout: db.Table.Layout, backend: []const u8) !void {
    const allocator = store.allocator;
    const index: db.IndexedTable.IndexDefinition = .{
        .name = "status_updated",
        .columns = &.{ .{ .field = 2 }, .{ .field = 3 } },
    };
    const split = try index.prefix(allocator, &.{.{ .text = "open" }});
    defer allocator.free(split);
    var table = try db.IndexedTable.create(store, .{
        .table = .{ .partition_width = 40_000, .shards = 4, .layout = layout },
        .primary_key = &.{.{ .field = 1 }},
        .indexes = &.{.{ .definition = index, .partitions = .{ .split_keys = &.{split}, .shards = 2 } }},
    }, &.{
        .{ .id = 1, .name = "id", .kind = .text },
        .{ .id = 2, .name = "status", .kind = .text },
        .{ .id = 3, .name = "updated_at", .kind = .int },
        .{ .id = 4, .name = "weight", .kind = .float, .nullable = true },
    });
    const inputs = try allocator.alloc(db.IndexedTable.Input, batch_size);
    defer allocator.free(inputs);
    const values = try allocator.alloc([4]db.Value, batch_size);
    defer allocator.free(values);
    const ids = try allocator.alloc([8]u8, batch_size);
    defer allocator.free(ids);

    const started = std.Io.Clock.awake.now(io);
    for (0..rows / batch_size) |batch| {
        for (inputs, values, ids, 0..) |*input, *cells, *id, i| {
            const n = batch * batch_size + i;
            _ = try std.fmt.bufPrint(id, "{d:0>8}", .{n});
            cells.* = .{
                .{ .text = id },
                .{ .text = if (n % 10 == 0) "open" else "closed" },
                .{ .int = @intCast(n) },
                if (n % 4 == 0) .null_value else .{ .float = @floatFromInt(n % 20) },
            };
            input.* = .{ .values = cells };
        }
        try table.putBatch(inputs);
    }
    const loaded = std.Io.Clock.awake.now(io);
    const filters: []const db.IndexedTable.Predicate = &.{
        .{ .field = 2, .op = .eq, .value = .{ .text = "open" } },
        .{ .field = 3, .op = .ge, .value = .{ .int = 990_000 } },
    };
    var verifier: Verify = .{};
    const page = try table.scan(.{
        .where = filters,
        .order_by = &.{.{ .field = 3, .direction = .desc }},
        .select = &.{3},
        .offset = skip,
        .limit = visits,
    }, &verifier, Verify.visit);
    const paged = std.Io.Clock.awake.now(io);
    if (!page.used_index or page.index_entries != (visits + skip) or page.rows_returned != visits or page.index_partitions != 1) return error.InvalidIndexPage;

    var counts = try db.GroupQuery.run(table, allocator, .{
        .where = filters,
        .by = &.{.{ .column = .{ .field = 3 }, .transform = .{ .integer_bucket = 5000 } }},
        .measures = &.{
            .{ .operation = .count },
            .{ .operation = .count, .column = .{ .field = 4 } },
            .{ .operation = .sum, .column = .{ .field = 4 } },
        },
    });
    defer counts.deinit();
    const aggregated = std.Io.Clock.awake.now(io);
    if (counts.groups.len != 2 or counts.scan.rows_examined != 1000) return error.InvalidGroups;
    for (counts.groups, 0..) |group, i| {
        if (group.keys[0].int != 990_000 + @as(i64, @intCast(i)) * 5000 or
            group.measures[0].count != 500 or group.measures[1].count != 250 or
            group.measures[2].sum.float != 2500) return error.InvalidAggregate;
    }
    var buffer: [320]u8 = undefined;
    const line = try std.fmt.bufPrint(&buffer, "{s} {s}: 1M rows, load {d} ms, page {d} us ({d} index entries), groups {d} us ({d} rows)\n", .{
        backend,
        @tagName(layout),
        @divTrunc(started.durationTo(loaded).toNanoseconds(), 1_000_000),
        @divTrunc(loaded.durationTo(paged).toNanoseconds(), 1_000),
        page.index_entries,
        @divTrunc(paged.durationTo(aggregated).toNanoseconds(), 1_000),
        counts.scan.rows_examined,
    });
    try std.Io.File.stdout().writeStreamingAll(io, line);
}

const Verify = struct {
    count: usize = 0,

    fn visit(raw: ?*anyopaque, _: db.Table.Route, _: u64, values: []const db.Value) db.Error!bool {
        const self: *Verify = @ptrCast(@alignCast(raw.?));
        const expected: i64 = @intCast(rows - (self.count + skip + 1) * 10);
        if (values[0].int != expected) return error.BadFormat;
        self.count += 1;
        return true;
    }
};
