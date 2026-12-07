const std = @import("std");
const db = @import("../root.zig");
const testing = std.testing;
const allocator = testing.allocator;

test "ordered binary KV splits pages, deletes keys and reopens old snapshots" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var entity = try db.Entity.create(&store, .kv, &.{});
    const empty = entity.snapshot;
    const total = 499;
    var value: [900]u8 = @splat(0x7d);
    for (0..total) |i| {
        const id: u16 = @intCast((i * 97) % total);
        const key = kvKey(id);
        std.mem.writeInt(u16, value[0..2], id, .big);
        try entity.putKV(&key, &value);
    }
    try entity.putKV("", "");
    const full = try db.Entity.open(&store, entity.snapshot);
    const item = (try full.getKV(allocator, &kvKey(360))).?;
    defer allocator.free(item);
    try testing.expectEqual(@as(u16, 360), std.mem.readInt(u16, item[0..2], .big));
    try testing.expectEqual(@as(usize, 900), item.len);
    const zero = (try full.getKV(allocator, "")).?;
    defer allocator.free(zero);
    try testing.expectEqual(@as(usize, 0), zero.len);

    const scanFn = struct {
        fn visit(context: ?*anyopaque, key: []const u8, bytes: []const u8) db.Error!bool {
            const next: *u16 = @ptrCast(@alignCast(context.?));
            if (!std.mem.eql(u8, &kvKey(next.*), key) or bytes.len != 900) return error.BadFormat;
            next.* += 1;
            return true;
        }
    }.visit;
    var next: u16 = 91;
    try testing.expect(try full.scanKV(.{ .start = &kvKey(91), .end = &kvKey(260) }, &next, scanFn));
    try testing.expectEqual(@as(u16, 260), next);
    try testing.expect(try entity.deleteKV(""));
    try testing.expect(!try entity.deleteKV(""));
    for (0..total) |i| try testing.expect(try entity.deleteKV(&kvKey(@intCast(i))));
    try testing.expectEqual(empty, entity.snapshot);
    try testing.expect((try entity.getKV(allocator, &kvKey(360))) == null);
    const still_there = (try full.getKV(allocator, &kvKey(360))).?;
    defer allocator.free(still_there);
    try testing.expectEqualSlices(u8, item, still_there);
}

fn kvKey(id: u16) [2]u8 {
    var key: [2]u8 = undefined;
    std.mem.writeInt(u16, &key, id, .big);
    return key;
}

test "KV, Table and Column store values larger than one Buddy block" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    const bytes = try allocator.alloc(u8, db.max_block_size + 5000);
    defer allocator.free(bytes);
    for (bytes, 0..) |*byte, i| byte.* = @truncate(i *% 11);
    var kv = try db.Entity.create(&store, .kv, &.{});
    const key = bytes[0..12000];
    try kv.putKV(key, bytes);
    const found = (try kv.getKV(allocator, key)).?;
    defer allocator.free(found);
    try testing.expectEqualSlices(u8, bytes, found);
    try testing.expect((try kv.getKV(allocator, key[0..10000])) == null);

    for ([_]db.Representation{ .table, .column }) |kind| {
        var entity = try db.Entity.create(&store, kind, &.{.{ .id = 9, .name = "payload", .kind = .bytes }});
        try entity.putRow(4, &.{.{ .bytes = bytes }});
        var row = (try entity.getRow(allocator, 4, null)).?;
        defer row.deinit();
        try testing.expectEqualSlices(u8, bytes, row.values[0].bytes);
    }
}

test "independent runtime schemas work for Table and Column, with packed typed values" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    const orders = [_]db.Field{
        .{ .id = 3, .name = "customer", .kind = .text },
        .{ .id = 1, .name = "price", .kind = .uint },
        .{ .id = 78, .name = "discount", .kind = .float, .nullable = true },
        .{ .id = 17, .name = "memo", .kind = .bytes, .nullable = true },
        .{ .id = 2, .name = "paid", .kind = .boolean },
        .{ .id = 13, .name = "delta", .kind = .int },
    };
    const values = [_]db.Value{
        .{ .text = "注文" },
        .{ .uint = std.math.maxInt(u64) },
        .null_value,
        .{ .bytes = &.{ 0, 255, 0 } },
        .{ .boolean = false },
        .{ .int = std.math.minInt(i64) },
    };
    const logs = [_]db.Field{.{ .id = 13, .name = "timestamp", .kind = .uint }};
    for ([_]db.Representation{ .table, .column }) |kind| {
        var order_entity = try db.Entity.create(&store, kind, &orders);
        var log_entity = try db.Entity.create(&store, kind, &logs);
        try order_entity.putRow(9, &values);
        try log_entity.putRow(9, &.{.{ .uint = 515 }});
        try testing.expectError(error.InvalidValue, log_entity.putRow(12, &.{.{ .int = 0 }}));
        try testing.expectError(error.UnknownField, order_entity.getRow(allocator, 9, &.{99}));
        var order = (try order_entity.getRow(allocator, 9, null)).?;
        defer order.deinit();
        for (order.values, &values) |actual, expected| try testing.expect(db.Value.eql(expected, actual));
        var log = (try log_entity.getRow(allocator, 9, null)).?;
        defer log.deinit();
        try testing.expectEqual(@as(u64, 515), log.values[0].uint);
        var definition = try order_entity.definition(allocator);
        defer definition.deinit();
        try testing.expectEqualStrings("paid", definition.fields[4].name);
        try testing.expectEqual(kind, try order_entity.representation());
    }
}

test "schema evolution reads old blocks with stable IDs and preserves snapshots" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    const original = [_]db.Field{
        .{ .id = 10, .name = "price", .kind = .int },
        .{ .id = 20, .name = "old_label", .kind = .text, .nullable = true },
        .{ .id = 30, .name = "remove_me", .kind = .boolean },
    };
    const revised = [_]db.Field{
        .{ .id = 20, .name = "label", .kind = .text, .nullable = true },
        .{ .id = 40, .name = "currency", .kind = .text, .default = .{ .text = "VND" } },
        original[0],
    };
    for ([_]db.Representation{ .table, .column }) |kind| {
        var entity = try db.Entity.create(&store, kind, &original);
        try entity.putRow(5, &.{ .{ .int = 125 }, .{ .text = "" }, .{ .boolean = false } });
        try entity.putRow(63, &.{ .{ .int = 500 }, .null_value, .{ .boolean = true } });
        const original_snapshot = entity.snapshot;
        try entity.alterSchema(&revised);
        var projected = (try entity.getRow(allocator, 5, &.{ 40, 10, 20 })).?;
        defer projected.deinit();
        try testing.expectEqualStrings("VND", projected.values[0].text);
        try testing.expectEqual(@as(i64, 125), projected.values[1].int);
        try testing.expectEqualStrings("", projected.values[2].text);
        try entity.putRow(5, &.{ .{ .text = "new" }, .{ .text = "USD" }, .{ .int = 300 } });
        try entity.putRow(64, &.{ .null_value, .{ .text = "VND" }, .{ .int = 2 } });
        var neighbor = (try entity.getRow(allocator, 63, null)).?;
        defer neighbor.deinit();
        try testing.expectEqual(db.Value.null_value, neighbor.values[0]);
        try testing.expectEqualStrings("VND", neighbor.values[1].text);
        try testing.expectEqual(@as(i64, 500), neighbor.values[2].int);
        try testing.expect(try entity.deleteRow(63));
        try testing.expect(!try entity.deleteRow(63));
        try testing.expect(!try entity.deleteRow(99999));
        try testing.expect((try entity.getRow(allocator, 63, null)) == null);
        try testing.expectError(error.UnknownField, entity.getRow(allocator, 5, &.{30}));
        const before_bad_schema = entity.snapshot;
        try testing.expectError(error.InvalidSchemaChange, entity.alterSchema(&original));
        try testing.expectEqual(before_bad_schema, entity.snapshot);
        const old = try db.Entity.open(&store, original_snapshot);
        var old_row = (try old.getRow(allocator, 5, null)).?;
        defer old_row.deinit();
        try testing.expectEqual(@as(i64, 125), old_row.values[0].int);
        try testing.expectEqual(false, old_row.values[2].boolean);
    }
}

test "range scans honor row-group boundaries, projections, and early stop" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    const fields = [_]db.Field{
        .{ .id = 88, .name = "score", .kind = .float },
        .{ .id = 31, .name = "flag", .kind = .boolean, .nullable = true },
    };
    const Scan = struct {
        ids: []const u64,
        visited: usize = 0,
        stop: bool = false,

        fn visit(ctx: ?*anyopaque, id: u64, values: []const db.Value) db.Error!bool {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            if (self.visited >= self.ids.len or self.ids[self.visited] != id) return error.BadFormat;
            if (values.len != 1 or values[0] != .float or values[0].float != 1.25) return error.BadFormat;
            self.visited += 1;
            return !self.stop;
        }
    };
    for ([_]db.Representation{ .table, .column }) |kind| {
        var entity = try db.Entity.create(&store, kind, &fields);
        for ([_]u64{ 130, 0, 64, 63, 133, std.math.maxInt(u64), 65 }) |id| {
            try entity.putRow(id, &.{ .{ .float = 1.25 }, .null_value });
        }
        var range: Scan = .{ .ids = &.{ 63, 64 } };
        try testing.expect(try entity.scanRows(.{ .start = 63, .end = 65 }, &.{88}, &range, Scan.visit));
        try testing.expectEqual(@as(usize, 2), range.visited);
        var empty: Scan = .{ .ids = &.{} };
        try testing.expect(try entity.scanRows(.{ .start = 100, .end = 10 }, &.{88}, &empty, Scan.visit));
        try testing.expect(try entity.scanRows(.{ .end = 0 }, &.{88}, &empty, Scan.visit));
        var tail: Scan = .{ .ids = &.{std.math.maxInt(u64)}, .stop = true };
        try testing.expect(!try entity.scanRows(.{ .start = std.math.maxInt(u64) }, &.{88}, &tail, Scan.visit));
        try testing.expectEqual(@as(usize, 1), tail.visited);
    }
}

test "an allocation failure leaves the published column snapshot readable" {
    const Scenario = struct {
        fn run(backing: std.mem.Allocator) !void {
            var store = db.Store.init(backing);
            defer store.deinit();
            var entity = try db.Entity.create(&store, .column, &.{
                .{ .id = 1, .name = "name", .kind = .text },
                .{ .id = 2, .name = "state", .kind = .boolean },
            });
            try entity.putRow(1, &.{ .{ .text = "first" }, .{ .boolean = false } });
            const old_address = entity.snapshot;
            entity.putRow(1, &.{ .{ .text = "changed" }, .{ .boolean = true } }) catch |err| {
                try testing.expectEqual(old_address, entity.snapshot);
                var old = (try entity.getRow(allocator, 1, null)).?;
                defer old.deinit();
                try testing.expectEqualStrings("first", old.values[0].text);
                try testing.expectEqual(false, old.values[1].boolean);
                return err;
            };
            try testing.expect(!std.mem.eql(u8, &old_address, &entity.snapshot));
        }
    };
    try testing.checkAllAllocationFailures(allocator, Scenario.run, .{});
}

test "column projection can read without loading an unselected column block" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var entity = try db.Entity.create(&store, .column, &.{
        .{ .id = 1, .name = "label", .kind = .text },
        .{ .id = 2, .name = "payload", .kind = .bytes },
    });
    const payload = "unselected column fixture";
    try entity.putRow(1, &.{ .{ .text = "selected" }, .{ .bytes = payload } });

    // Temporarily remove precisely the block containing the second column.
    var found: ?db.Hash = null;
    var iterator = store.blocks.iterator();
    while (iterator.next()) |entry| {
        const hash = entry.key_ptr.*;
        const block = try store.view(hash);
        if (block.kind == .column and std.mem.endsWith(u8, block.payload, payload)) {
            found = hash;
            break;
        }
    }
    const removed = store.blocks.fetchRemove(found orelse return error.BadFormat).?;
    defer store.blocks.putAssumeCapacity(removed.key, removed.value);

    var row = (try entity.getRow(allocator, 1, &.{1})).?;
    defer row.deinit();
    try testing.expectEqualStrings("selected", row.values[0].text);
    try testing.expectError(error.MissingBlock, entity.getRow(allocator, 1, null));
}
