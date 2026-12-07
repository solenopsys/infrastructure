const std = @import("std");
const db = @import("behemoth");
const adapter = @import("behemoth_buddy");
const buddy = @import("buddy");

extern "c" fn mkstemp([*:0]u8) c_int;
extern "c" fn close(c_int) c_int;
extern "c" fn unlink([*:0]const u8) c_int;

test "row and column snapshots reopen from the real Buddy file" {
    for ([_]db.Table.Layout{ .row, .column }) |layout| try checkBuddy(layout);
}

fn checkBuddy(layout: db.Table.Layout) !void {
    const allocator = std.testing.allocator;
    var path = "/tmp/behemoth-table-XXXXXX".* ++ [_:0]u8{0};
    const fd = mkstemp(&path);
    try std.testing.expect(fd >= 0);
    _ = close(fd);
    defer _ = unlink(&path);

    var before: db.Hash = undefined;
    var latest: db.Hash = undefined;
    {
        var file = try buddy.Store.openFile(allocator, &path, 16);
        defer file.deinit();
        var store = db.Store.initBacked(allocator, adapter.backing(&file));
        defer store.deinit();
        var table = try db.Table.create(&store, .{ .partition_width = 1000, .shards = 2, .layout = layout }, &.{
            .{ .id = 7, .name = "total", .kind = .uint },
            .{ .id = 9, .name = "note", .kind = .text },
        });
        const values = [_]db.Value{ .{ .uint = 2 }, .{ .text = "order" } };
        const rows = try allocator.alloc(db.Table.Input, 3000);
        defer allocator.free(rows);
        for (rows, 0..) |*row, i| row.* = .{ .id = i, .values = &values };
        try table.putBatch(rows);
        before = table.snapshot;
        const real_backing = store.backing.?;
        store.backing.?.flush = struct {
            fn fail(_: *anyopaque) db.Error!void {
                return error.StorageFailure;
            }
        }.fail;
        try std.testing.expectError(error.StorageFailure, table.putBatch(&.{
            .{ .id = 999, .values = &.{ .{ .uint = 99 }, .{ .text = "unpublished" } } },
        }));
        try std.testing.expectEqual(before, table.snapshot);
        try std.testing.expectEqual(@as(u128, 2), (try table.summarize(.{ .start = 999, .end = 1000 }, &.{}, 7)).sum.?.uint);
        store.backing = real_backing;
        try table.putBatch(&.{
            .{ .id = 999, .values = &.{ .{ .uint = 9 }, .{ .text = "updated" } } },
            .{ .id = 3001, .values = &values },
        });
        latest = table.snapshot;
        try std.testing.expectEqual(@as(usize, 0), store.stats().blocks);
    }

    var file = try buddy.Store.openFile(allocator, &path, 16);
    defer file.deinit();
    var store = db.Store.initBacked(allocator, adapter.backing(&file));
    defer store.deinit();
    const old = try db.Table.open(&store, before);
    const table = try db.Table.open(&store, latest);
    try std.testing.expectEqual(layout, table.layout());

    const range: db.Table.Range = .{ .start = 998, .end = 1002 };
    try std.testing.expectEqual(@as(u128, 8), (try old.summarize(range, &.{}, 7)).sum.?.uint);
    const summary = try table.summarize(range, &.{}, 7);
    try std.testing.expectEqual(@as(usize, 4), summary.count);
    try std.testing.expectEqual(@as(u128, 15), summary.sum.?.uint);
    const parallel = try table.summarizeParallel(std.testing.io, 2, range, &.{}, 7);
    try std.testing.expectEqual(@as(usize, 2), parallel.workers);
    try std.testing.expectEqual(summary.count, parallel.summary.count);
    try std.testing.expectEqual(summary.sum.?.uint, parallel.summary.sum.?.uint);
    const Visit = struct {
        fn verify(_: ?*anyopaque, _: db.Table.Route, id: u64, fields: []const db.Value) db.Error!bool {
            if (id != 999 or fields.len != 1 or fields[0] != .text) return error.BadFormat;
            if (!std.mem.eql(u8, fields[0].text, "updated")) return error.BadFormat;
            return true;
        }
    };
    const row = try table.scan(.{ .ids = .{ .start = 999 }, .select = &.{9}, .limit = 1 }, null, Visit.verify);
    try std.testing.expectEqual(@as(usize, 1), row.rows_examined);
    try std.testing.expectEqual(@as(usize, 1), row.rows_returned);
    try std.testing.expectEqual(@as(usize, 3001), (try table.summarize(.{}, &.{}, null)).count);
    try std.testing.expectEqual(@as(usize, 0), store.stats().blocks);
}

test "sharded KV reopens from Buddy and keeps older key ranges" {
    const allocator = std.testing.allocator;
    var path = "/tmp/behemoth-kv-XXXXXX".* ++ [_:0]u8{0};
    const fd = mkstemp(&path);
    try std.testing.expect(fd >= 0);
    _ = close(fd);
    defer _ = unlink(&path);
    var old_hash: db.Hash = undefined;
    var new_hash: db.Hash = undefined;
    {
        var file = try buddy.Store.openFile(allocator, &path, 16);
        defer file.deinit();
        var store = db.Store.initBacked(allocator, adapter.backing(&file));
        defer store.deinit();
        var kv = try db.KV.create(&store, .{ .split_keys = &.{ "b", "d" }, .shards = 3 });
        try kv.putBatch(&.{
            .{ .key = "a", .value = "lower" },
            .{ .key = "b", .value = "middle" },
            .{ .key = "ba", .value = "prefix" },
            .{ .key = "d", .value = "higher" },
        });
        old_hash = kv.snapshot;
        try kv.put("ba", "updated");
        try std.testing.expect(try kv.delete("b"));
        new_hash = kv.snapshot;
    }

    var file = try buddy.Store.openFile(allocator, &path, 16);
    defer file.deinit();
    var store = db.Store.initBacked(allocator, adapter.backing(&file));
    defer store.deinit();
    const old = try db.KV.open(&store, old_hash);
    const latest = try db.KV.open(&store, new_hash);
    const first = try old.countParallel(std.testing.io, 3, .all);
    try std.testing.expectEqual(@as(usize, 3), first.workers);
    try std.testing.expectEqual(@as(usize, 4), first.keys);
    try std.testing.expect((try latest.get(allocator, "b")) == null);
    const stored = (try latest.get(allocator, "ba")).?;
    defer allocator.free(stored);
    try std.testing.expectEqualStrings("updated", stored);
    const prefix = try latest.countParallel(std.testing.io, 3, .{ .prefix = "b" });
    try std.testing.expectEqual(@as(usize, 1), prefix.keys);
}

test "an interrupted registry publish reloads the previous catalog head from Buddy" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temp_dir = std.testing.tmpDir(.{ .iterate = true });
    defer temp_dir.cleanup();
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const printed = try std.fmt.bufPrint(path_buffer[0 .. path_buffer.len - 1], "/proc/self/fd/{d}/registry.buddy", .{temp_dir.dir.handle});
    path_buffer[printed.len] = 0;
    const path = path_buffer[0..printed.len :0];
    const head: db.CatalogHead = .{ .io = io, .dir = temp_dir.dir };
    const scope: db.Scope = .{ .tenant = "club", .module = "rp-registry", .store = "catalog" };
    var previous: db.Hash = undefined;
    {
        var file = try buddy.Store.openFile(allocator, path, 16);
        defer file.deinit();
        var store = db.Store.initBacked(allocator, adapter.backing(&file));
        defer store.deinit();
        var catalog = try db.Catalog.create(&store, head);

        var start = try catalog.begin(scope);
        defer start.deinit();
        try db.Registry.install(&start);
        try db.Registry.replaceLayer(&start, "club", &.{
            .{ .name = "orders", .digest = "old" },
            .{ .name = "retired", .digest = "gone" },
        });
        previous = try start.commit();

        var interrupted = try catalog.begin(scope);
        defer interrupted.deinit();
        try db.Registry.replaceLayer(&interrupted, "club", &.{.{ .name = "orders", .digest = "new" }});
        // The prospective KV snapshot has already reached Buddy, then the
        // second batch fails. The head must still reference the old catalog.
        const staged = try interrupted.kv("modules");
        try std.testing.expect(file.outputLength(staged.snapshot) != null);
        try std.testing.expectError(error.DuplicateKey, db.Registry.replaceLayer(&interrupted, "converged", &.{
            .{ .name = "bad", .digest = "1" },
            .{ .name = "bad", .digest = "2" },
        }));
        try std.testing.expectError(error.TransactionClosed, interrupted.commit());
        try std.testing.expectEqual(previous, (try head.read()).?);
    }

    var file = try buddy.Store.openFile(allocator, path, 16);
    defer file.deinit();
    var store = db.Store.initBacked(allocator, adapter.backing(&file));
    defer store.deinit();
    var catalog = try db.Catalog.open(&store, head);
    try std.testing.expectEqual(previous, catalog.snapshot);
    const restored = (try db.Registry.resolve(try catalog.view(scope), allocator, "club", "orders")).?;
    defer allocator.free(restored);
    try std.testing.expectEqualStrings("old", restored);
    const still_present = (try db.Registry.resolve(try catalog.view(scope), allocator, "club", "retired")).?;
    defer allocator.free(still_present);
    try std.testing.expectEqualStrings("gone", still_present);

    var stale = try db.Catalog.open(&store, head);
    var next = try catalog.begin(scope);
    defer next.deinit();
    try db.Registry.replaceLayer(&next, "club", &.{.{ .name = "orders", .digest = "new" }});
    const committed = try next.commit();
    const reopened = try db.Catalog.open(&store, head);
    try std.testing.expectEqual(committed, reopened.snapshot);
    try std.testing.expect((try db.Registry.resolve(try reopened.view(scope), allocator, "club", "retired")) == null);

    var competing = try stale.begin(scope);
    defer competing.deinit();
    try db.Registry.replaceLayer(&competing, "club", &.{.{ .name = "orders", .digest = "stale" }});
    try std.testing.expectError(error.Conflict, competing.commit());
    try std.testing.expectEqual(committed, (try head.read()).?);
}

test "indexed column table, schema and unique keys reopen from the same Buddy catalog" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temporary = std.testing.tmpDir(.{ .iterate = true });
    defer temporary.cleanup();
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const name = try std.fmt.bufPrint(path_buffer[0 .. path_buffer.len - 1], "/proc/self/fd/{d}/indexed.buddy", .{temporary.dir.handle});
    path_buffer[name.len] = 0;
    const path = path_buffer[0..name.len :0];
    const head: db.CatalogHead = .{ .io = io, .dir = temporary.dir };
    const scope: db.Scope = .{ .tenant = "club", .module = "sales", .store = "targets" };
    const fields = [_]db.Field{
        .{ .id = 1, .name = "id", .kind = .text },
        .{ .id = 2, .name = "email", .kind = .text },
    };
    var old_head: db.Hash = undefined;
    {
        var file = try buddy.Store.openFile(allocator, path, 16);
        defer file.deinit();
        var store = db.Store.initBacked(allocator, adapter.backing(&file));
        defer store.deinit();
        var catalog = try db.Catalog.create(&store, head);
        var initial = try catalog.begin(scope);
        defer initial.deinit();
        var table = try initial.createIndexedTable("targets", .{
            .table = .{ .partition_width = 1, .layout = .column, .shards = 3 },
            .primary_key = &.{.{ .field = 1 }},
            .indexes = &.{.{ .definition = .{
                .name = "email",
                .columns = &.{.{ .field = 2 }},
                .unique = true,
            } }},
        }, &fields);
        try table.putBatch(&.{
            .{ .values = &.{ .{ .text = "first" }, .{ .text = "one" } } },
            .{ .values = &.{ .{ .text = "second" }, .{ .text = "two" } } },
        });
        try initial.stageIndexedTable("targets", table);
        old_head = try initial.commit();
        var next = try catalog.begin(scope);
        defer next.deinit();
        table = try next.indexedTable("targets");
        try table.alterSchema(&(fields ++ [_]db.Field{.{ .id = 3, .name = "status", .kind = .int, .default = .{ .int = 10 } }}));
        try table.applyBatch(&.{
            .{ .delete = .{ .primary = &.{.{ .text = "first" }} } },
            .{ .patch = .{
                .key = .{ .primary = &.{.{ .text = "second" }} },
                .cells = &.{.{ .field = 2, .value = .{ .text = "one" } }},
            } },
        }, null);
        try next.stageIndexedTable("targets", table);
        _ = try next.commit();
    }

    var file = try buddy.Store.openFile(allocator, path, 16);
    defer file.deinit();
    var store = db.Store.initBacked(allocator, adapter.backing(&file));
    defer store.deinit();
    const catalog = try db.Catalog.open(&store, head);
    const old = try (try db.Catalog.viewSnapshot(&store, old_head, scope)).indexedTable("targets");
    try std.testing.expectEqual(@as(?u64, 1), try old.lookupId(&.{.{ .text = "first" }}));
    const latest = try (try catalog.view(scope)).indexedTable("targets");
    try std.testing.expectEqual(@as(?u64, null), try latest.lookupId(&.{.{ .text = "first" }}));
    const Read = struct {
        fn verify(_: ?*anyopaque, _: db.Table.Route, id: u64, row: []const db.Value) db.Error!bool {
            if (id != 2 or row[0].int != 10 or !std.mem.eql(u8, row[1].text, "second")) return error.BadFormat;
            return true;
        }
    };
    const stats = try latest.scan(.{
        .where = &.{.{ .field = 2, .op = .eq, .value = .{ .text = "one" } }},
        .select = &.{ 3, 1 },
    }, null, Read.verify);
    try std.testing.expect(stats.used_index);
    try std.testing.expectEqual(@as(usize, 1), stats.rows_returned);
}
