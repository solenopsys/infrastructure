const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const binary = @import("../storage/format.zig");
const Error = @import("../errors.zig").Error;

const Hash = blocks.Hash;
const Store = blocks.Store;

pub const Partitioning = struct {
    offsets: []const u8,
    cuts: []const u8,
    count: usize,

    pub fn save(store: *Store, keys: []const []const u8) Error!Hash {
        var bytes: binary.Bytes = .empty;
        defer bytes.deinit(store.allocator);
        const headers = try binary.length(keys.len);
        try binary.append(u32, &bytes, store.allocator, headers);
        const header_size = (keys.len + 1) * @sizeOf(u32);
        @memset(try bytes.addManyAsSlice(store.allocator, header_size), 0);
        for (keys, 0..) |key, index| {
            if (key.len == 0 or (index != 0 and std.mem.order(u8, keys[index - 1], key) != .lt)) {
                return error.InvalidPartitioning;
            }
            try bytes.appendSlice(store.allocator, key);
            binary.write(u32, bytes.items[(index + 2) * 4 ..], try binary.length(bytes.items.len - header_size - 4));
        }
        return store.put(.kv_partitioning, bytes.items);
    }

    // The config is cached by the owning store so a point lookup can route
    // without fetching the split points from the backing again.
    pub fn load(store: *Store, hash: Hash) Error!Partitioning {
        var reader: binary.Reader = .{ .remaining = try store.payload(.kv_partitioning, hash) };
        const count: usize = try reader.int(u32);
        if (count >= reader.remaining.len / 4) return error.BadFormat;
        const offsets = try reader.take((count + 1) * 4);
        const result: Partitioning = .{ .offsets = offsets, .cuts = reader.remaining, .count = count };
        if (result.offset(0) != 0 or result.offset(count) != result.cuts.len) return error.BadFormat;
        for (0..count) |index| {
            const start = result.offset(index);
            const end = result.offset(index + 1);
            if (start >= end or end > result.cuts.len) return error.BadFormat;
            if (index > 0 and std.mem.order(u8, result.splitKey(index - 1), result.cuts[start..end]) != .lt) {
                return error.BadFormat;
            }
        }
        return result;
    }

    fn offset(self: Partitioning, index: usize) usize {
        return std.mem.readInt(u32, self.offsets[index * 4 ..][0..4], .little);
    }

    /// Divide whole partitions into two contiguous ranges. The cut belongs to the right.
    pub fn middleCut(self: Partitioning) ?[]const u8 {
        return if (self.count == 0) null else self.splitKey(self.count / 2);
    }

    fn splitKey(self: Partitioning, index: usize) []const u8 {
        return self.cuts[self.offset(index)..self.offset(index + 1)];
    }

    pub fn partition(self: Partitioning, value: []const u8) u64 {
        return self.find(value, true);
    }

    pub fn upperPartition(self: Partitioning, value: []const u8) u64 {
        return self.find(value, false) + 1;
    }

    fn find(self: Partitioning, value: []const u8, after_equal: bool) usize {
        var first: usize = 0;
        var end = self.count;
        while (first < end) {
            const mid = first + (end - first) / 2;
            const order = std.mem.order(u8, self.splitKey(mid), value);
            if (order == .lt or (order == .eq and after_equal)) {
                first = mid + 1;
            } else {
                end = mid;
            }
        }
        return first;
    }
};

pub const State = struct {
    partitioning: Hash,
    shards: u32,
    root: ?Hash,

    pub fn save(self: State, store: *Store) Error!Hash {
        var bytes: [69]u8 = undefined;
        @memcpy(bytes[0..32], &self.partitioning);
        binary.write(u32, bytes[32..], self.shards);
        bytes[36] = @intFromBool(self.root != null);
        const len: usize = if (self.root) |root| blk: {
            @memcpy(bytes[37..69], &root);
            break :blk 69;
        } else 37;
        return store.put(.kv_snapshot, bytes[0..len]);
    }

    pub fn load(store: *Store, hash: Hash) Error!State {
        var reader: binary.Reader = .{ .remaining = try store.payload(.kv_snapshot, hash) };
        const partitioning = (try reader.take(32))[0..32].*;
        const shards = try reader.int(u32);
        if (shards == 0) return error.BadFormat;
        const root: ?Hash = switch (try reader.int(u8)) {
            0 => null,
            1 => (try reader.take(32))[0..32].*,
            else => return error.BadFormat,
        };
        try reader.done();
        return .{ .partitioning = partitioning, .shards = shards, .root = root };
    }
};

test "ordered split points assign exact key to right side and exclusive end to left" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    try t.expectError(error.InvalidPartitioning, Partitioning.save(&store, &.{ "z", "z" }));
    const p = try Partitioning.load(&store, try Partitioning.save(&store, &.{ "b", "d" }));
    try t.expectEqualStrings("d", p.middleCut().?);
    const single = try Partitioning.load(&store, try Partitioning.save(&store, &.{}));
    try t.expect(single.middleCut() == null);
    try t.expectEqual(0, p.partition("a"));
    try t.expectEqual(1, p.partition("b"));
    try t.expectEqual(2, p.upperPartition("d"));
    try t.expectEqual(3, p.upperPartition("e"));
}
