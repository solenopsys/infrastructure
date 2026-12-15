const std = @import("std");
const db = @import("../root.zig");
const testing = std.testing;
const allocator = testing.allocator;

const scope: db.Scope = .{ .tenant = "shop-a", .module = "orders", .store = "main" };

test "tuple keys preserve signed, unsigned, and text order and encode whole field prefixes" {
    const first = try db.KeyTuple.encode(allocator, &.{ .{ .text = "a\x00" }, .{ .signed = -9 } });
    defer allocator.free(first);
    const second = try db.KeyTuple.encode(allocator, &.{ .{ .text = "a\x00" }, .{ .signed = 4 } });
    defer allocator.free(second);
    const prefix = try db.KeyTuple.encode(allocator, &.{.{ .text = "a\x00" }});
    defer allocator.free(prefix);
    const neighbor = try db.KeyTuple.encode(allocator, &.{.{ .text = "a\x00b" }});
    defer allocator.free(neighbor);
    try testing.expect(std.mem.startsWith(u8, first, prefix));
    try testing.expect(std.mem.startsWith(u8, second, prefix));
    try testing.expect(!std.mem.startsWith(u8, neighbor, prefix));
    try testing.expectEqual(std.math.Order.lt, std.mem.order(u8, first, second));
    const small = try db.KeyTuple.encode(allocator, &.{.{ .unsigned = 3 }});
    defer allocator.free(small);
    const large = try db.KeyTuple.encode(allocator, &.{.{ .unsigned = 256 }});
    defer allocator.free(large);
    try testing.expectEqual(std.math.Order.lt, std.mem.order(u8, small, large));
}

test "one scoped catalog commit publishes a table and its unique index" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    const before = catalog.snapshot;
    var tx = try catalog.begin(scope);
    defer tx.deinit();
    var competing = try catalog.begin(scope);
    defer competing.deinit();

    var orders = try tx.createTable("orders", .{ .partition_width = 1000 }, &.{
        .{ .id = 1, .name = "status", .kind = .text },
    });
    var primary = try tx.createKV("external-id", .{});
    try testing.expectError(error.EntityExists, tx.createKV("orders", .{}));
    try orders.putBatch(&.{.{ .id = 1, .values = &.{.{ .text = "open" }} }});
    try db.SecondaryIndex.putUnique(&primary, allocator, &.{.{ .text = "order-x" }}, "1");
    try testing.expectError(error.UniqueViolation, db.SecondaryIndex.putUnique(&primary, allocator, &.{.{ .text = "order-x" }}, "2"));
    try tx.stageTable("orders", orders);
    try tx.stageKV("external-id", primary);
    try testing.expectError(error.MissingEntity, (try catalog.view(scope)).kv("external-id"));
    _ = try tx.commit();
    try testing.expectError(error.Conflict, competing.commit());
    try testing.expectError(error.TransactionClosed, tx.commit());

    const external = try (try catalog.view(scope)).kv("external-id");
    const key = try db.SecondaryIndex.key(allocator, .unique, &.{.{ .text = "order-x" }}, "");
    defer allocator.free(key);
    const row = (try external.get(allocator, key)).?;
    defer allocator.free(row);
    try testing.expectEqualStrings("1", row);
    try testing.expectEqual(@as(usize, 1), (try (try (try catalog.view(scope)).table("orders")).summarize(.{}, &.{}, null)).count);
    try testing.expectError(error.MissingEntity, (try db.Catalog.viewSnapshot(&store, before, scope)).table("orders"));
    try testing.expectError(error.MissingEntity, (try catalog.view(.{ .tenant = "shop-b", .module = "orders", .store = "main" })).table("orders"));
}

test "visible orders join distinct tag hits before pagination and retain older index roots" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    {
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        try db.Orders.install(&tx, .{});
        try db.Orders.putBatch(&tx, &.{
            .{ .id = "hidden", .status = "open", .updated_at = 99 },
            .{ .id = "one", .status = "open", .updated_at = 30 },
            .{ .id = "two", .status = "open", .updated_at = 30 },
            .{ .id = "three", .status = "open", .updated_at = 5 },
            .{ .id = "closed", .status = "closed", .updated_at = 40 },
        });
        try db.Orders.grantBatch(&tx, &.{
            .{ .order_id = "one", .tag = "team" },
            .{ .order_id = "one", .tag = "me" },
            .{ .order_id = "two", .tag = "team" },
            .{ .order_id = "three", .tag = "me" },
            .{ .order_id = "closed", .tag = "me" },
            .{ .order_id = "hidden", .tag = "private" },
        });
        _ = try tx.commit();
    }
    const before = catalog.snapshot;
    var page = try db.Orders.listVisible(try catalog.view(scope), allocator, .{
        .tags = &.{ "team", "me", "me" },
        .status = "open",
        .offset = 1,
        .limit = 1,
    });
    defer page.deinit();
    try testing.expectEqual(@as(usize, 3), page.total_count);
    try testing.expectEqual(@as(usize, 5), page.index_hits);
    try testing.expectEqual(@as(usize, 4), page.orders_probed);
    try testing.expectEqual(@as(usize, 1), page.items.len);
    try testing.expectEqualStrings("two", page.items[0].id);

    var tx = try catalog.begin(scope);
    defer tx.deinit();
    try db.Orders.revokeBatch(&tx, &.{.{ .order_id = "two", .tag = "team" }});
    _ = try tx.commit();
    var old = try db.Orders.listVisible(try db.Catalog.viewSnapshot(&store, before, scope), allocator, .{ .tags = &.{"team"} });
    defer old.deinit();
    try testing.expectEqual(@as(usize, 2), old.total_count);
    var now = try db.Orders.listVisible(try catalog.view(scope), allocator, .{ .tags = &.{"team"} });
    defer now.deinit();
    try testing.expectEqual(@as(usize, 1), now.total_count);
    const snapshot = try db.Catalog.viewSnapshot(&store, before, scope);
    const visible = (try db.Orders.getVisible(snapshot, allocator, "two", "team")).?;
    defer allocator.free(visible.status);
    try testing.expectEqualStrings("open", visible.status);
    try testing.expectEqual(30, visible.updated_at);
    try testing.expect(try db.Orders.getVisible(snapshot, allocator, "hidden", "team") == null);
    try testing.expect(try db.Orders.getVisible(try catalog.view(scope), allocator, "two", "team") == null);
    const reverse = try (try catalog.view(scope)).kv("access_tags_by_order");
    const removed = try db.SecondaryIndex.key(allocator, .non_unique, &.{.{ .text = "two" }}, "team");
    defer allocator.free(removed);
    try testing.expect((try reverse.get(allocator, removed)) == null);
}

test "replacement of a layer removes stale names and leaves other layers visible" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    var tx = try catalog.begin(scope);
    defer tx.deinit();
    try db.Registry.install(&tx);
    try db.Registry.replaceLayer(&tx, "club", &.{
        .{ .name = "orders", .digest = "old" },
        .{ .name = "retired", .digest = "gone" },
    });
    try db.Registry.replaceLayer(&tx, "club-ext", &.{.{ .name = "orders", .digest = "extension" }});
    _ = try tx.commit();
    var change = try catalog.begin(scope);
    defer change.deinit();
    try db.Registry.replaceLayer(&change, "club", &.{.{ .name = "orders", .digest = "new" }});
    _ = try change.commit();
    const view = try catalog.view(scope);
    try testing.expect((try db.Registry.resolve(view, allocator, "club", "retired")) == null);
    const current = (try db.Registry.resolve(view, allocator, "club", "orders")).?;
    defer allocator.free(current);
    try testing.expectEqualStrings("new", current);
    const other = (try db.Registry.resolve(view, allocator, "club-ext", "orders")).?;
    defer allocator.free(other);
    try testing.expectEqualStrings("extension", other);
}

test "migration marker and its data are committed together per scope" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    const Fixture = struct {
        fn create(tx: *db.CatalogTransaction, _: ?*anyopaque) db.Error!void {
            _ = try tx.createKV("initialize", .{});
            if (tx.commit()) |_| {
                return error.BadFormat;
            } else |failure| {
                if (failure != error.MigrationInProgress) return failure;
            }
        }
        fn fail(tx: *db.CatalogTransaction, context: ?*anyopaque) db.Error!void {
            try create(tx, context);
            return error.InvalidValue;
        }
    };
    {
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        try testing.expectError(error.InvalidValue, tx.applyMigration("initialize", null, Fixture.fail));
        try testing.expectError(error.TransactionClosed, tx.commit());
    }
    try testing.expect(!(try (try catalog.view(scope)).hasMigration("initialize")));
    try testing.expectError(error.MissingEntity, (try catalog.view(scope)).kv("initialize"));
    {
        var tx = try catalog.begin(scope);
        defer tx.deinit();
        try testing.expect(try tx.applyMigration("initialize", null, Fixture.create));
        try testing.expect(!(try tx.applyMigration("initialize", null, Fixture.create)));
        _ = try tx.commit();
    }
    const view = try catalog.view(scope);
    try testing.expect(try view.hasMigration("initialize"));
    _ = try view.kv("initialize");

    var replay = try catalog.begin(scope);
    defer replay.deinit();
    try testing.expect(!(try replay.applyMigration("initialize", null, Fixture.create)));
}

test "replacing a large layer prunes its old pages and preserves neighbors" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var catalog = try db.Catalog.create(&store, null);
    const total = 3_000;
    const names = try allocator.alloc([18]u8, total);
    defer allocator.free(names);
    const entries = try allocator.alloc(db.Registry.Module, total);
    defer allocator.free(entries);
    for (entries, names, 0..) |*entry, *name, i| {
        entry.* = .{ .name = try std.fmt.bufPrint(name, "module-{d}", .{i}), .digest = "old" };
    }
    var load = try catalog.begin(scope);
    defer load.deinit();
    try db.Registry.install(&load);
    try db.Registry.replaceLayer(&load, "club", entries);
    try db.Registry.replaceLayer(&load, "club-base", &.{.{ .name = "extra", .digest = "keep" }});
    const before = try load.commit();
    var publish = try catalog.begin(scope);
    defer publish.deinit();
    try db.Registry.replaceLayer(&publish, "club", &.{.{ .name = "module-37", .digest = "current" }});
    _ = try publish.commit();

    const view = try catalog.view(scope);
    const modules = try view.kv("modules");
    const prefix = try db.KeyTuple.encode(allocator, &.{.{ .text = "club" }});
    defer allocator.free(prefix);
    try testing.expectEqual(@as(usize, 1), (try modules.countParallel(testing.io, 1, .{ .prefix = prefix })).keys);
    const original = try (try db.Catalog.viewSnapshot(&store, before, scope)).kv("modules");
    try testing.expectEqual(@as(usize, total), (try original.countParallel(testing.io, 1, .{ .prefix = prefix })).keys);
    const neighbor = (try db.Registry.resolve(view, allocator, "club-base", "extra")).?;
    defer allocator.free(neighbor);
    try testing.expectEqualStrings("keep", neighbor);
}
