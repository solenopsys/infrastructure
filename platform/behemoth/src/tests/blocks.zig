const std = @import("std");
const db = @import("../root.zig");
const testing = std.testing;
const allocator = testing.allocator;

test "Buddy block addresses include the format and padding, with physical deduplication" {
    var store = db.Store.init(allocator);
    defer store.deinit();
    const empty = try db.Entity.create(&store, .kv, &.{});
    const block = try store.raw(empty.snapshot);
    try testing.expectEqual(db.min_block_size, block.len);
    var address: db.Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(block, &address, .{});
    try testing.expectEqual(empty.snapshot, address);
    const same = try db.Entity.create(&store, .kv, &.{});
    try testing.expectEqual(empty.snapshot, same.snapshot);
    try testing.expectEqual(@as(usize, 1), store.stats().blocks);
    try testing.expectEqual(@as(usize, db.min_block_size), store.stats().bytes);
}
