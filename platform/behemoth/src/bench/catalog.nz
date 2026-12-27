const std = @import("std");
const db = @import("behemoth");

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;
    const size = 1_000_000;
    const batch_size = 10_000;
    const scope: db.Scope = .{ .tenant = "shop", .module = "rp-orders", .store = "orders" };
    var store = db.Store.init(allocator);
    defer store.deinit();
    const started = std.Io.Clock.awake.now(io);
    var catalog = try db.Catalog.create(&store, null);
    const rows = try allocator.alloc(db.Orders.Order, batch_size);
    defer allocator.free(rows);
    const ids = try allocator.alloc([10]u8, batch_size);
    defer allocator.free(ids);
    const grants = try allocator.alloc(db.Orders.Grant, batch_size + 2);
    defer allocator.free(grants);

    var split_bytes: [19][10]u8 = undefined;
    var splits: [19][]const u8 = undefined;
    for (&split_bytes, &splits, 1..) |*bytes, *split, i| {
        bytes.* = idOf(i * 50_000);
        split.* = bytes;
    }

    for (0..size / batch_size) |batch| {
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        if (batch == 0) try db.Orders.install(&tx, .{ .split_keys = &splits, .shards = 4 });
        for (rows, ids, grants[0..batch_size], 0..) |*row, *id, *grant, i| {
            const n = batch * batch_size + i;
            id.* = idOf(n);
            row.* = .{ .id = id, .updated_at = n, .status = if (batch % 2 == 0) "open" else "closed" };
            grant.* = .{ .tag = "background", .order_id = id };
        }
        grants[batch_size] = .{ .tag = "team", .order_id = &ids[0] };
        grants[batch_size + 1] = .{ .tag = "member", .order_id = &ids[0] };
        try db.Orders.putBatch(&tx, rows);
        try db.Orders.grantBatch(&tx, grants[0 .. batch_size + (if (batch % 2 == 0) @as(usize, 2) else 1)]);
        _ = try tx.commit();
    }
    const loaded = std.Io.Clock.awake.now(io);
    var page = try db.Orders.listVisible(try catalog.view(scope), allocator, .{
        .tags = &.{ "team", "member" },
        .status = "open",
        .offset = 5,
        .limit = 25,
    });
    defer page.deinit();
    const finished = std.Io.Clock.awake.now(io);
    if (page.total_count != 50 or page.index_hits != 150 or page.orders_probed != 100 or page.items.len != 25) {
        return error.BadAcceptanceResult;
    }
    for (page.items, 0..) |row, i| {
        const expected = 980_000 - (i + 5) * 20_000;
        if (row.updated_at != expected or !std.mem.eql(u8, row.id, &idOf(expected))) return error.BadAcceptanceOrder;
    }

    var buffer: [256]u8 = undefined;
    const result = try std.fmt.bufPrint(
        &buffer,
        "Orders 1M: loaded orders and both ACL indexes in {d} ms; page in {d} us; {d} tag hits, {d} order probes, total {d}\n",
        .{
            @divTrunc(started.durationTo(loaded).toNanoseconds(), 1_000_000),
            @divTrunc(loaded.durationTo(finished).toNanoseconds(), 1000),
            page.index_hits,
            page.orders_probed,
            page.total_count,
        },
    );
    try std.Io.File.stdout().writeStreamingAll(io, result);
}

fn idOf(n: usize) [10]u8 {
    var result: [10]u8 = undefined;
    var value = n;
    var index = result.len;
    while (index > 0) {
        index -= 1;
        result[index] = '0' + @as(u8, @intCast(value % 10));
        value /= 10;
    }
    return result;
}
