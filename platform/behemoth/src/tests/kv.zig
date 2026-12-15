const std = @import("std");
const db = @import("../root.zig");
const testing = std.testing;
const allocator = testing.allocator;

test "KV batches route ordered binary keys and preserve snapshots" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    try testing.expectError(error.InvalidPartitioning, db.KV.create(&store, .{ .split_keys = &.{ "z", "a" } }));
    try testing.expectError(error.InvalidPartitioning, db.KV.create(&store, .{ .split_keys = &.{ "a", "a" } }));
    var kv = try db.KV.create(&store, .{ .split_keys = &.{ "b", "d", "\xff" }, .shards = 4 });
    try kv.putBatch(&.{
        .{ .key = "\xff\x00", .value = "ff0" },
        .{ .key = "", .value = "empty key" },
        .{ .key = "d", .value = "" },
        .{ .key = "\xff\xff", .value = "ff" },
        .{ .key = "b", .value = "old" },
        .{ .key = "ba", .value = "da" },
        .{ .key = "a", .value = "below" },
    });
    const original = try db.KV.open(&store, kv.snapshot);
    try testing.expectEqual(@as(u64, 1), kv.route("b").partition);
    try testing.expectEqual(@as(u32, 3), kv.route("\xff").shard);
    const empty_value = (try kv.get(allocator, "d")).?;
    defer allocator.free(empty_value);
    try testing.expectEqual(@as(usize, 0), empty_value.len);
    const missing = try kv.get(allocator, "bb");
    try testing.expect(missing == null);
    try testing.expectError(error.DuplicateKey, kv.putBatch(&.{
        .{ .key = "b", .value = "bad 1" },
        .{ .key = "d", .value = "bad 2" },
        .{ .key = "b", .value = "bad 3" },
    }));
    try testing.expectEqual(original.snapshot, kv.snapshot);
    try kv.put("b", "new");
    try testing.expect(try kv.delete("d"));
    try testing.expect(!try kv.delete("d"));
    try testing.expect((try kv.get(allocator, "d")) == null);
    const old_value = (try original.get(allocator, "b")).?;
    defer allocator.free(old_value);
    const new_value = (try kv.get(allocator, "b")).?;
    defer allocator.free(new_value);
    try testing.expectEqualStrings("old", old_value);
    try testing.expectEqualStrings("new", new_value);

    const Scan = struct {
        keys: []const []const u8,
        offset: usize = 0,

        fn visit(context: ?*anyopaque, _: db.KV.Route, key: []const u8, _: []const u8) db.Error!bool {
            const self: *@This() = @ptrCast(@alignCast(context.?));
            if (self.offset >= self.keys.len or !std.mem.eql(u8, self.keys[self.offset], key)) return error.BadFormat;
            self.offset += 1;
            return true;
        }
    };
    var ranged: Scan = .{ .keys = &.{ "a", "b" } };
    const selected = try kv.scan(.{ .keys = .{ .range = .{ .start = "a", .end = "d" } }, .limit = 2 }, &ranged, Scan.visit);
    try testing.expectEqual(@as(usize, 2), selected.keys);
    try testing.expectEqual(@as(usize, 2), selected.partitions);
    var prefix: Scan = .{ .keys = &.{ "\xff\x00", "\xff\xff" } };
    const prefixed = try kv.scan(.{ .keys = .{ .prefix = "\xff" } }, &prefix, Scan.visit);
    try testing.expectEqual(@as(usize, 2), prefixed.keys);
    try testing.expectEqual(@as(usize, 1), prefixed.partitions);

    const all = try original.countParallel(testing.io, 4, .all);
    try testing.expectEqual(@as(usize, 7), all.keys);
    try testing.expectEqual(@as(usize, 4), all.partitions);
    try testing.expectEqual(@as(usize, 4), all.workers);
    const after = try kv.countParallel(testing.io, 4, .all);
    try testing.expectEqual(@as(usize, 6), after.keys);
    try testing.expectEqual(@as(usize, 3), after.partitions);
    const before_d = try original.countParallel(testing.io, 2, .{ .range = .{ .start = "b", .end = "d" } });
    try testing.expectEqual(@as(usize, 2), before_d.keys);
    try testing.expectEqual(@as(usize, 1), before_d.partitions);
    const none = try kv.countParallel(testing.io, 4, .{ .range = .{ .start = "b", .end = "a" } });
    try testing.expectEqual(@as(usize, 0), none.workers);
    const limited = try original.countParallel(testing.io, 2, .{ .prefix = "" });
    try testing.expectEqual(@as(usize, 7), limited.keys);
    try testing.expectEqual(@as(usize, 2), limited.workers);

    var batch = try original.getMany(allocator, &.{ "ba", "bb", "d", "ba" });
    defer batch.deinit();
    try testing.expectEqualStrings("da", batch.values[0].?);
    try testing.expect(batch.values[1] == null);
    try testing.expectEqualStrings("", batch.values[2].?);
    try testing.expectEqualStrings("da", batch.values[3].?);
    var reversed: Scan = .{ .keys = &.{ "d", "ba", "b" } };
    const reverse_page = try original.scan(.{
        .keys = .{ .range = .{ .start = "a", .end = "\xff\xff", .reverse = true } },
        .offset = 1,
        .limit = 3,
    }, &reversed, Scan.visit);
    try testing.expectEqual(@as(usize, 3), reverse_page.keys);
    try testing.expectEqual(@as(usize, 2), try kv.deleteRange(.{ .prefix = "b" }));
    try testing.expect((try kv.get(allocator, "ba")) == null);
    try testing.expectEqualStrings("da", batch.values[0].?);
}

test "sharded KV looks up a large binary key and overflow value" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    var kv = try db.KV.create(&store, .{ .split_keys = &.{"m"}, .shards = 2 });
    var large_key: [512]u8 = @splat(0xf0);
    large_key[32] = 0;
    const payload = try allocator.alloc(u8, db.max_block_size + 11);
    defer allocator.free(payload);
    for (payload, 0..) |*byte, index| byte.* = @truncate(index);
    try kv.put(&large_key, payload);
    const result = (try kv.get(allocator, &large_key)).?;
    defer allocator.free(result);
    try testing.expectEqualSlices(u8, payload, result);
    const count = try kv.countParallel(testing.io, 4, .{ .prefix = large_key[0..33] });
    try testing.expectEqual(@as(usize, 1), count.keys);
    try testing.expectEqual(@as(usize, 1), count.workers);
}

test "14 one-time token survives unrelated cleanup, stale consumers cannot commit" {
    const t = std.testing;
    const a = t.allocator;
    var store = db.Store.init(a);
    defer store.deinit();
    var cat = try db.Catalog.create(&store, null);
    const scope = db.Scope{ .tenant = "A", .module = "oauth", .store = "states" };
    var tx = try cat.begin(scope);
    defer tx.deinit();
    var kv = try tx.createKV("tokens", .{ .split_keys = &.{ "magic/", "oauth/" }, .shards = 3 });
    try db.Expiring.put(&kv, "oauth/1", "expired", 10);
    try db.Expiring.put(&kv, "oauth/2", "active", 11);
    try db.Expiring.put(&kv, "oauth/3", "", 9);
    try db.Expiring.put(&kv, "magic/1", "other", 9);
    try t.expect(try db.Expiring.get(kv, a, "oauth/1", 10) == null);
    try t.expectEqual(1, try db.Expiring.purge(&kv, .{ .prefix = "oauth/" }, 10, 1));
    try t.expectEqual(1, try db.Expiring.purge(&kv, .{ .prefix = "oauth/" }, 10, 5));
    const other = (try db.Expiring.get(kv, a, "magic/1", 8)).?;
    defer a.free(other);
    try t.expectEqualStrings("other", other);
    try tx.stageKV("tokens", kv);
    _ = try tx.commit();
    var stale = try cat.begin(scope);
    defer stale.deinit();
    var copy = try stale.kv("tokens");
    try t.expect(try copy.delete("oauth/2"));
    try stale.stageKV("tokens", copy);
    const got = (try db.Expiring.consume(&cat, scope, "tokens", a, "oauth/2", 10)).?;
    defer a.free(got);
    try t.expectEqualStrings("active", got);
    try t.expectError(error.Conflict, stale.commit());
    try t.expect(try db.Expiring.consume(&cat, scope, "tokens", a, "oauth/2", 10) == null);
    try t.expect(try db.Expiring.consume(&cat, scope, "tokens", a, "magic/1", 10) == null);
}

test "15 repeated and shared chunks retain order and survive replacement and removal" {
    const t = std.testing;
    var store = db.Store.init(t.allocator);
    defer store.deinit();
    var kv = try db.KV.create(&store, .{ .split_keys = &.{ "f", "r" }, .shards = 3 });
    const Sink = struct {
        bytes: std.ArrayList(u8) = .empty,
        fn add(ptr: ?*anyopaque, data: []const u8) db.Error!void {
            const self: *@This() = @ptrCast(@alignCast(ptr.?));
            try self.bytes.appendSlice(t.allocator, data);
        }
    };
    var sink = Sink{};
    defer sink.bytes.deinit(t.allocator);
    try db.ChunkFiles.replace(&kv, "file", &.{ "X", "Y", "X" });
    try db.ChunkFiles.replace(&kv, "second", &.{"X"});
    const old = kv.snapshot;
    try t.expect(try db.ChunkFiles.remove(&kv, "file"));
    try t.expect(!try db.ChunkFiles.remove(&kv, "file"));
    try db.ChunkFiles.read(kv, "second", &sink, Sink.add);
    try t.expectEqualStrings("X", sink.bytes.items);
    sink.bytes.clearRetainingCapacity();
    try db.ChunkFiles.read(try db.KV.open(&store, old), "file", &sink, Sink.add);
    try t.expectEqualStrings("XYX", sink.bytes.items);
    try db.ChunkFiles.replace(&kv, "second", &.{});
    try t.expectEqual(0, try kv.deleteRange(.{ .prefix = "c" }));
    try t.expectEqual(0, try kv.deleteRange(.{ .prefix = "r" }));
}

test "adaptive binary KV ranges span independent leaf blocks in one partition" {
    const t = std.testing;
    var store = db.Store.init(t.allocator);
    defer store.deinit();
    var kv = try db.KV.create(&store, .{});
    var keys: [2048][2]u8 = undefined;
    var rows: [2048]db.KV.Input = undefined;
    for (&keys, &rows, 0..) |*key, *row, index| {
        std.mem.writeInt(u16, key, @intCast(index), .big);
        row.* = .{ .key = key, .value = "test" };
    }
    try kv.putBatch(&rows);
    const root = kv.snapshot;
    const all = try kv.countAdaptive(t.io, 7, .all);
    try t.expectEqual(7, all.workers);
    try t.expectEqual(2048, all.keys);
    const limited = try kv.countAdaptive(t.io, 8, .{ .range = .{ .start = &keys[203], .end = &keys[1017], .reverse = true } });
    try t.expectEqual(814, limited.keys);
    try t.expectEqual(root, kv.snapshot);
}
