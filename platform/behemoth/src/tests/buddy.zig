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

test "Buddy recovers archived event ids, token consumption and request receipts across restarts" {
    const t = std.testing;
    const a = t.allocator;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const name = try std.fmt.bufPrint(&buf, "/proc/self/fd/{d}/archive.buddy", .{tmp.dir.handle});
    buf[name.len] = 0;
    const path = buf[0..name.len :0];
    const head = db.CatalogHead{ .io = t.io, .dir = tmp.dir };
    const source = db.Scope{ .tenant = "one", .module = "test", .store = "hot" };
    const target = db.Scope{ .tenant = "one", .module = "test", .store = "cold" };
    const move = db.Archive{ .entity = "events", .target_store = "cold", .receipts = "moves", .operation_id = "first", .timestamp = 2, .id = 1, .limit = 2 };
    const fields = [_]db.Field{ .{ .id = 1, .name = "id", .kind = .int }, .{ .id = 2, .name = "ts", .kind = .int } };
    for (0..3) |phase| {
        var file = try buddy.Store.openFile(a, path, 16);
        defer file.deinit();
        var store = db.Store.initBacked(a, adapter.backing(&file));
        defer store.deinit();
        var cat = if (phase == 0) try db.Catalog.create(&store, head) else try db.Catalog.open(&store, head);
        if (phase == 0) {
            for ([_]db.Scope{ source, target }, 0..) |scope, index| {
                var tx = try cat.begin(scope);
                defer tx.deinit();
                var events = try tx.createIndexedTable("events", .{ .table = .{ .partition_width = 1, .layout = if (index == 0) .row else .column }, .primary_key = &.{.{ .field = 1 }} }, &fields);
                if (index == 0) {
                    _ = try tx.createKV("moves", .{});
                    var tokens = try tx.createKV("tokens", .{});
                    try db.Expiring.put(&tokens, "key", "payload", 11);
                    try tx.stageKV("tokens", tokens);
                    try events.putBatch(&.{
                        .{ .values = &.{ .{ .int = 1 }, .{ .int = 9 } } }, .{ .values = &.{ .{ .int = 2 }, .{ .int = 8 } } }, .{ .values = &.{ .{ .int = 3 }, .{ .int = 8 } } },
                    });
                    try tx.stageIndexedTable("events", events);
                }
                _ = try tx.commit();
            }
            const before = cat.snapshot;
            const saved = store.backing.?;
            store.backing.?.flush = struct {
                fn fail(_: *anyopaque) db.Error!void {
                    return error.StorageFailure;
                }
            }.fail;
            try t.expectError(error.StorageFailure, move.run(&cat, source));
            store.backing = saved;
            try t.expectEqual(before, (try head.read()).?);
        } else if (phase == 1) {
            const token = (try db.Expiring.consume(&cat, source, "tokens", a, "key", 10)).?;
            defer a.free(token);
            try t.expectEqualStrings("payload", token);
            try t.expectEqual(2, try move.run(&cat, source));
        } else {
            const root = cat.snapshot;
            try t.expectEqual(2, try move.run(&cat, source));
            try t.expect(try db.Expiring.consume(&cat, source, "tokens", a, "key", 10) == null);
            try t.expectEqual(root, cat.snapshot);
            const source_events = try (try cat.view(source)).indexedTable("events");
            try t.expect((try source_events.lookupId(&.{.{ .int = 1 }})) != null);
            const report = db.Report{ .nodes = &.{
                .{ .scan = .{ .name = "events", .where = &.{.{ .field = 2, .op = .eq, .value = .{ .int = 8 } }} } },
                .{ .aggregate = .{ .input = 0, .query = .{ .measures = &.{ .{ .operation = .count }, .{ .operation = .sum, .column = .{ .field = 1 } } } } } },
            } };
            var result = try report.run(try cat.view(target), a);
            defer result.deinit();
            try t.expectEqual(2, result.groups[0].measures[0].count);
            try t.expectEqual(5, result.groups[0].measures[1].sum.int);
            const archived = try (try cat.view(target)).indexedTable("events");
            var parallel = try db.GroupQuery.runParallel(archived, a, t.io, 2, report.nodes[1].aggregate.query);
            defer parallel.deinit();
            try t.expectEqual(2, parallel.scan.workers);
            try t.expectEqual(5, parallel.groups[0].measures[1].sum.int);
        }
    }
}

test "streaming column scan reads over 100 windows using a bounded allocator" {
    const t = std.testing;
    const a = t.allocator;
    var path = "/tmp/behemoth-window-XXXXXX".* ++ [_:0]u8{0};
    const fd = mkstemp(&path);
    try t.expect(fd >= 0);
    _ = close(fd);
    defer _ = unlink(&path);
    var file = try buddy.Store.openFile(a, &path, 64);
    defer file.deinit();
    const rows = 2048;
    var key_root: db.Hash = undefined;
    var root: db.Hash = undefined;
    {
        var store = db.Store.initBacked(a, adapter.backing(&file));
        defer store.deinit();
        var table = try db.Table.create(&store, .{ .layout = .column, .partition_width = 1 << 24 }, &.{.{ .id = 1, .name = "ts", .kind = .uint }});
        const entries = try a.alloc(db.Table.Input, rows);
        defer a.free(entries);
        const values = try a.alloc(db.Value, rows);
        defer a.free(values);
        for (entries, values, 0..) |*row, *v, index| {
            v.* = .{ .uint = index };
            row.* = .{ .id = index * 1024, .values = @as(*[1]db.Value, v) };
        }
        try table.putBatch(entries);
        var hot = try db.KV.create(&store, .{});
        try hot.put("hot", "value");
        key_root = hot.snapshot;
        root = table.snapshot;
    }
    // Every group has its own manifest and column block of at least 4 KiB.
    var memory: [128 * 1024]u8 = undefined;
    try t.expect(rows * 2 * db.min_block_size > memory.len * 100);
    var fixed = std.heap.FixedBufferAllocator.init(&memory);
    var store = db.Store.initBacked(fixed.allocator(), adapter.backing(&file));
    defer store.deinit();
    const table = try db.Table.open(&store, root);
    const total = try table.summarize(.{}, &.{}, 1);
    try t.expectEqual(rows, total.count);
    try t.expectEqual(rows * (rows - 1) / 2, total.sum.?.uint);
    var budget = try db.Budget.Node.init(a, 256 * 1024, .{ .cache = 64 * 1024, .cursors = 128 * 1024, .queues = 32 * 1024, .aggregates = 32 * 1024 });
    var cache = db.Store.initBacked(budget.cache.allocator(), adapter.backing(&file));
    defer cache.deinit();
    var scan = db.Store.initBacked(budget.cursors.allocator(), adapter.backing(&file));
    defer scan.deinit();
    const Probe = struct {
        hot: db.KV,
        queue: std.mem.Allocator,
        reads: usize = 0,
        blocks: usize = 0,
        fn visit(ptr: ?*anyopaque, _: db.Table.Route, _: u64, _: []const db.Value) db.Error!bool {
            const self: *@This() = @ptrCast(@alignCast(ptr.?));
            const v = (try self.hot.getWithStore(self.hot.store, self.queue, "hot")) orelse return error.BadFormat;
            defer self.queue.free(v);
            if (!std.mem.eql(u8, v, "value")) return error.BadFormat;
            const blocks = self.hot.store.stats().blocks;
            if (self.reads != 0 and blocks != self.blocks) return error.BadFormat;
            self.blocks = blocks;
            self.reads += 1;
            return true;
        }
    };
    var probe = Probe{ .hot = try db.KV.open(&cache, key_root), .queue = budget.queues.allocator() };
    _ = try (try db.Table.open(&scan, root)).scan(.{ .select = &.{1} }, &probe, Probe.visit);
    try t.expectEqual(rows, probe.reads);
    try t.expect(probe.blocks > 0);
    try t.expectEqual(0, budget.queues.live);
    try t.expect(budget.cursors.peak <= 128 * 1024);
    try t.expectEqual(0, store.stats().blocks);
}
