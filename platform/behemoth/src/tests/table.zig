const std = @import("std");
const db = @import("../root.zig");
const testing = std.testing;
const allocator = testing.allocator;

test "row and column tables bulk upsert, preserve snapshots, and prune by primary key" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| try checkPartitionedTable(layout);
}

fn checkPartitionedTable(layout: db.Table.Layout) !void {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var table = try db.Table.create(&store, .{ .partition_width = 1000, .shards = 3, .layout = layout }, &.{
        .{ .id = 1, .name = "amount", .kind = .uint, .nullable = true },
        .{ .id = 2, .name = "paid", .kind = .boolean },
    });
    const count = 3000;
    const inputs = try allocator.alloc(db.Table.Input, count);
    defer allocator.free(inputs);
    const fields = try allocator.alloc([2]db.Value, count);
    defer allocator.free(fields);
    for (inputs, fields, 0..) |*input, *values, i| {
        const id = count - i - 1;
        values.* = .{ .{ .uint = id }, .{ .boolean = id % 2 == 0 } };
        input.* = .{ .id = id, .values = values };
    }
    try table.putBatch(inputs);
    const old = try db.Table.open(&store, table.snapshot);
    try testing.expectEqual(layout, old.layout());
    const previous = table.snapshot;

    const both = [_]db.Value{ .{ .uint = 9999 }, .{ .boolean = true } };
    try testing.expectError(error.DuplicateKey, table.putBatch(&.{
        .{ .id = 1, .values = &both }, .{ .id = 1, .values = &both },
    }));
    try testing.expectEqual(previous, table.snapshot);

    try table.putBatch(&.{
        .{ .id = 1599, .values = &both },
        .{ .id = 799, .values = &both },
        .{ .id = 6001, .values = &.{ .null_value, .{ .boolean = false } } },
        .{ .id = 5001, .values = &both },
    });
    const paid = [_]db.Table.Predicate{.{ .field = 2, .op = .eq, .operand = .{ .boolean = true } }};
    const RowCheck = struct {
        seen: usize = 0,
        fn visit(context: ?*anyopaque, target: db.Table.Route, id: u64, row: []const db.Value) db.Error!bool {
            const self: *@This() = @ptrCast(@alignCast(context.?));
            if (id != 998 + self.seen * 2 or target.partition != id / 1000 or target.shard != id / 1000 % 3) return error.BadFormat;
            if (row.len != 1 or row[0].uint != id) return error.BadFormat;
            self.seen += 1;
            return true;
        }
    };
    var rows: RowCheck = .{};
    const stats = try table.scan(.{
        .ids = .{ .start = 998, .end = 1004 },
        .where = &paid,
        .select = &.{1},
    }, &rows, RowCheck.visit);
    try testing.expectEqual(@as(usize, 2), stats.partitions);
    try testing.expectEqual(@as(usize, 6), stats.rows_examined);
    try testing.expectEqual(@as(usize, 3), stats.rows_returned);
    try testing.expectEqual(@as(usize, 3), rows.seen);

    try testing.expectEqual(@as(u128, 2_999 * 3_000 / 2), (try old.summarize(.{}, &.{}, 1)).sum.?.uint);
    const updated = try table.summarize(.{ .start = 1599, .end = 1600 }, &paid, 1);
    try testing.expectEqual(@as(u128, 9999), updated.sum.?.uint);
    const with_null = try table.summarize(.{ .start = 6000 }, &.{.{ .field = 1, .op = .is_null }}, 1);
    try testing.expectEqual(@as(usize, 1), with_null.count);
    try testing.expectEqual(@as(usize, 0), with_null.non_null);
    try testing.expect(with_null.sum == null);
    try testing.expectEqual(@as(usize, count + 2), (try table.summarize(.{}, &.{}, null)).count);
    try testing.expectError(error.InvalidQuery, table.summarize(.{}, &.{}, 2));

    const parallel = try table.summarizeParallel(testing.io, 4, .{}, &.{}, 1);
    const serial = try table.summarize(.{}, &.{}, 1);
    try testing.expectEqual(serial.count, parallel.summary.count);
    try testing.expectEqual(serial.non_null, parallel.summary.non_null);
    try testing.expectEqual(serial.sum.?.uint, parallel.summary.sum.?.uint);
    try testing.expectEqual(@as(usize, 3), parallel.workers);
    try testing.expectEqual(@as(usize, 5), parallel.stats.partitions);
    const filtered = try table.summarizeParallel(testing.io, 2, .{ .start = 998, .end = 1004 }, &paid, 1);
    try testing.expectEqual(@as(usize, 2), filtered.workers);
    try testing.expectEqual(@as(usize, 6), filtered.stats.rows_examined);
    try testing.expectEqual(@as(u128, 3_000), filtered.summary.sum.?.uint);
    const single = try table.summarizeParallel(testing.io, 1, .{}, &.{}, 1);
    try testing.expectEqual(@as(usize, 1), single.workers);
    try testing.expectEqual(serial.sum.?.uint, single.summary.sum.?.uint);
    const empty_parallel = try table.summarizeParallel(testing.io, 4, .{ .start = 4010, .end = 4020 }, &.{}, null);
    try testing.expectEqual(@as(usize, 0), empty_parallel.workers);
}

test "row and column batch merges cover interleaved keys, page boundaries, and maximum keys" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| try checkInterleaved(layout);
}

fn checkInterleaved(layout: db.Table.Layout) !void {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var table = try db.Table.create(&store, .{ .partition_width = 1, .shards = 4, .layout = layout }, &.{
        .{ .id = 8, .name = "size", .kind = .int },
    });
    const max = std.math.maxInt(u64);
    try table.putBatch(&.{
        .{ .id = max, .values = &.{.{ .int = -2 }} },
        .{ .id = 0, .values = &.{.{ .int = 2 }} },
        .{ .id = max - 1, .values = &.{.{ .int = 5 }} },
    });
    try testing.expectEqual(@as(i128, 5), (try table.summarize(.{ .end = max, .start = max - 1 }, &.{}, 8)).sum.?.int);
    try testing.expectEqual(@as(i128, 3), (try table.summarize(.{ .start = max - 1 }, &.{}, 8)).sum.?.int);

    table = try db.Table.create(&store, .{ .partition_width = 100_000, .layout = layout }, &.{
        .{ .id = 8, .name = "size", .kind = .int },
    });
    const count = 8000;
    const inputs = try allocator.alloc(db.Table.Input, count);
    defer allocator.free(inputs);
    const values = [_]db.Value{.{ .int = 1 }};
    for (inputs, 0..) |*input, i| input.* = .{ .id = i * 2 + 1, .values = &values };
    try table.putBatch(inputs);
    const old = table;
    for (inputs, 0..) |*input, i| input.* = .{ .id = i * 2, .values = &values };
    try table.putBatch(inputs);
    try testing.expectEqual(@as(usize, count * 2), (try table.summarize(.{}, &.{}, null)).count);
    try testing.expectEqual(@as(usize, 349), (try table.summarize(.{ .start = 2900, .end = 3249 }, &.{}, null)).count);
    try testing.expectEqual(@as(i128, count), (try old.summarize(.{}, &.{}, 8)).sum.?.int);
}

test "column queries open projection blocks only for matching rows" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var table = try db.Table.create(&store, .{ .partition_width = 1500, .shards = 2, .layout = .column }, &.{
        .{ .id = 1, .name = "active", .kind = .boolean },
        .{ .id = 2, .name = "message", .kind = .text },
    });
    const text = "only present in the projected column";
    try table.putBatch(&.{.{ .id = 1024, .values = &.{ .{ .boolean = true }, .{ .text = text } } }});

    var projected_block: ?db.Hash = null;
    var blocks = store.blocks.iterator();
    while (blocks.next()) |entry| {
        const hash = entry.key_ptr.*;
        const view = try store.view(hash);
        if (view.kind == .column and std.mem.endsWith(u8, view.payload, text)) {
            projected_block = hash;
            break;
        }
    }
    const removed = store.blocks.fetchRemove(projected_block orelse return error.BadFormat).?;
    defer store.blocks.putAssumeCapacity(removed.key, removed.value);

    const Visit = struct {
        fn discard(_: ?*anyopaque, _: db.Table.Route, _: u64, _: []const db.Value) db.Error!bool {
            return true;
        }
    };
    const selected = try table.scan(.{
        .where = &.{.{ .field = 1, .op = .eq, .operand = .{ .boolean = false } }},
        .select = &.{2},
    }, null, Visit.discard);
    try testing.expectEqual(@as(usize, 1), selected.rows_examined);
    try testing.expectEqual(@as(usize, 0), selected.rows_returned);
    try testing.expectError(error.MissingBlock, table.scan(.{ .select = &.{2} }, null, Visit.discard));
}
