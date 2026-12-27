const std = @import("std");
const db = @import("behemoth");

pub fn main(init: std.process.Init) !void {
    for ([_]db.Table.Layout{ .row, .column }) |layout| {
        var store = db.Store.init(init.gpa);
        defer store.deinit();
        try exercise(&store, init.io, layout, "RAM");
    }
}

pub fn exercise(store: *db.Store, io: std.Io, layout: db.Table.Layout, backing: []const u8) !void {
    const allocator = store.allocator;
    const count = 1_000_000;
    const batch_size = 10_000;
    const partition_width = 50_000;
    const begin = std.Io.Clock.awake.now(io);
    var table = try db.Table.create(store, .{ .partition_width = partition_width, .shards = 4, .layout = layout }, &.{
        .{ .id = 1, .name = "amount", .kind = .uint },
        .{ .id = 2, .name = "active", .kind = .boolean },
        .{ .id = 3, .name = "name", .kind = .text },
    });
    const rows = try allocator.alloc(db.Table.Input, batch_size);
    defer allocator.free(rows);
    const values = try allocator.alloc([3]db.Value, batch_size);
    defer allocator.free(values);
    for (0..count / batch_size) |batch| {
        for (rows, values, 0..) |*row, *fields, i| {
            const id = batch * batch_size + i;
            fields.* = .{ .{ .uint = id }, .{ .boolean = id % 2 == 0 }, .{ .text = "sample" } };
            row.* = .{ .id = id, .values = fields };
        }
        try table.putBatch(rows);
    }
    const loaded = std.Io.Clock.awake.now(io);
    const all = try table.summarize(.{}, &.{}, 1);
    const serial_end = std.Io.Clock.awake.now(io);
    const parallel = try table.summarizeParallel(io, 4, .{}, &.{}, 1);
    const parallel_end = std.Io.Clock.awake.now(io);
    if (all.count != count or all.sum.?.uint != (count - 1) * count / 2) return error.BadChecksum;
    if (parallel.summary.count != all.count or parallel.summary.sum.?.uint != all.sum.?.uint or parallel.workers != 4) {
        return error.BadParallelChecksum;
    }
    const filters = [_]db.Table.Predicate{.{ .field = 2, .op = .eq, .operand = .{ .boolean = true } }};
    const range: db.Table.Range = .{ .start = 499_950, .end = 500_050 };
    const narrow_serial = try table.summarize(range, &filters, 1);
    const narrow_serial_end = std.Io.Clock.awake.now(io);
    const narrow = try table.summarizeParallel(io, 4, range, &filters, 1);
    const finished = std.Io.Clock.awake.now(io);
    if (narrow.workers != 2 or narrow.stats.partitions != 2 or narrow.stats.rows_examined != 100 or narrow.summary.count != 50) {
        return error.BadRange;
    }
    if (narrow_serial.sum.?.uint != narrow.summary.sum.?.uint) return error.BadRangeChecksum;
    var stats_buffer: [384]u8 = undefined;
    const message = try std.fmt.bufPrint(
        &stats_buffer,
        "{s} table 1M ({s}): load {d} ms; full count+sum: serial {d} us, parallel ({d} workers) {d} us; range: serial {d} us, parallel ({d} workers) {d} us\n",
        .{
            @tagName(layout),
            backing,
            @divTrunc(begin.durationTo(loaded).toNanoseconds(), 1_000_000),
            @divTrunc(loaded.durationTo(serial_end).toNanoseconds(), 1000),
            parallel.workers,
            @divTrunc(serial_end.durationTo(parallel_end).toNanoseconds(), 1000),
            @divTrunc(parallel_end.durationTo(narrow_serial_end).toNanoseconds(), 1000),
            narrow.workers,
            @divTrunc(narrow_serial_end.durationTo(finished).toNanoseconds(), 1000),
        },
    );
    try std.Io.File.stdout().writeStreamingAll(io, message);
    if (store.backing == null) {
        const memory = try std.fmt.bufPrint(&stats_buffer, "{d} MiB of RAM blocks including snapshots\n", .{
            store.stats().bytes / (1024 * 1024),
        });
        try std.Io.File.stdout().writeStreamingAll(io, memory);
    }
}
