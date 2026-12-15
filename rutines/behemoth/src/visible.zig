const std = @import("std");
const db = @import("behemoth");
const orders = @import("orders.zig");

/// The trusted host binds a filter to a client session. The slices must live
/// through all queries on this session. No access tags travel in client messages.
pub const Filter = struct {
    endpoint: u16,
    connection_id: u32 = 0,
    tags: []const []const u8,
    status: ?[]const u8 = null,
};

const Entry = struct {
    bytes: []const u8,
    id: []const u8,
    updated_at: u64,

    fn before(_: void, a: Entry, b: Entry) bool {
        return worst({}, a, b) == .gt;
    }
    fn worst(_: void, a: Entry, b: Entry) std.math.Order {
        if (a.updated_at != b.updated_at) return std.math.order(a.updated_at, b.updated_at);
        return std.mem.order(u8, b.id, a.id);
    }
};

const Heap = std.PriorityQueue(Entry, void, Entry.worst);
pub const Page = struct {
    grants: db.KV,
    allocator: ?std.mem.Allocator = null,
    filter: Filter,
    ids_only: bool = false,
    skip: usize,
    left: usize,
    total: u32 = 0,
    heaps: [2]Heap = .{ .empty, .empty },
    positions: [2]usize = .{ 0, 0 },
    emitting: bool = false,

    pub fn deinit(self: *Page) void {
        const alloc = self.allocator orelse self.grants.store.allocator;
        for (&self.heaps) |*heap| {
            for (heap.items) |entry| alloc.free(entry.bytes);
            heap.deinit(alloc);
        }
    }

    fn visible(self: *const Page, row: db.Orders.Order) db.Error!bool {
        if (self.filter.status) |status| if (!std.mem.eql(u8, status, row.status)) return false;
        const alloc = self.allocator orelse self.grants.store.allocator;
        for (self.filter.tags) |tag| {
            const key = try db.SecondaryIndex.key(alloc, .non_unique, &.{.{ .text = row.id }}, tag);
            defer alloc.free(key);
            if (try self.grants.get(alloc, key)) |value| {
                defer alloc.free(value);
                return true;
            }
        }
        return false;
    }

    pub fn collect(self: *Page, shard: u1, batch: []const u8) db.Error!void {
        var bytes = batch;
        while (bytes.len != 0) {
            const start = bytes;
            const row = (try orders.next(&bytes)).?;
            if (!try self.visible(row)) continue;
            self.total = std.math.add(u32, self.total, 1) catch return error.InvalidQuery;
            if (self.left == 0) continue;
            const window = std.math.add(usize, self.skip, self.left) catch return error.InvalidQuery;
            const heap = &self.heaps[shard];
            const alloc = self.allocator orelse self.grants.store.allocator;
            var entry = Entry{ .bytes = undefined, .id = row.id, .updated_at = row.updated_at };
            if (heap.count() == window) {
                if (!Entry.before({}, entry, heap.peek().?)) continue;
                alloc.free(heap.pop().?.bytes);
            }
            // The IPC block returns to storage after this callback.
            const offset: usize = if (self.ids_only) 2 else 4;
            if (self.ids_only) {
                const encoded = try alloc.alloc(u8, offset + row.id.len);
                std.mem.writeInt(u16, encoded[0..2], @intCast(row.id.len), .little);
                @memcpy(encoded[2..], row.id);
                entry.bytes = encoded;
            } else entry.bytes = try alloc.dupe(u8, start[0 .. start.len - bytes.len]);
            errdefer alloc.free(entry.bytes);
            entry.id = entry.bytes[offset..][0..row.id.len];
            try heap.push(alloc, entry);
        }
    }

    pub fn prepare(self: *Page) void {
        self.emitting = true;
        for (&self.heaps) |*heap| std.mem.sortUnstable(Entry, heap.items, {}, Entry.before);
        self.left = @min(self.left, self.total -| self.skip);
        if (self.left != 0) self.seek();
    }

    // Compare prefixes whose lengths sum to at most skip. The earlier last
    // entry and everything before it in that shard must be outside the page.
    fn seek(self: *Page) void {
        while (self.skip > 1) {
            const a = self.heaps[0].items[self.positions[0]..];
            const b = self.heaps[1].items[self.positions[1]..];
            if (a.len == 0 or b.len == 0) {
                self.positions[self.leading()] += self.skip;
                self.skip = 0;
                return;
            }
            const i = @min(a.len, self.skip / 2);
            const j = @min(b.len, self.skip - i);
            const shard: u1 = if (Entry.before({}, a[i - 1], b[j - 1])) 0 else 1;
            const count = if (shard == 0) i else j;
            self.positions[shard] += count;
            self.skip -= count;
        }
        if (self.skip == 1) {
            self.positions[self.leading()] += 1;
            self.skip = 0;
        }
    }

    fn leading(self: *const Page) u1 {
        const a = self.heaps[0].items[self.positions[0]..];
        const b = self.heaps[1].items[self.positions[1]..];
        return if (b.len == 0 or (a.len != 0 and Entry.before({}, a[0], b[0]))) 0 else 1;
    }

    pub fn emit(self: *Page, buf: *[orders.capacity]u8) struct { len: u32, count: u32 } {
        var len: u32 = 0;
        var count: u32 = 0;
        while (self.left != 0 and count < orders.quantum) {
            const shard = self.leading();
            const entry = self.heaps[shard].items[self.positions[shard]];
            if (entry.bytes.len > buf.len - len) break;
            @memcpy(buf[len..][0..entry.bytes.len], entry.bytes);
            len += @intCast(entry.bytes.len);
            count += 1;
            self.left -= 1;
            self.positions[shard] += 1;
        }
        return .{ .len = len, .count = count };
    }
};

test "merge breaks equal timestamps by binary ID and skips once across both shards" {
    var a = [_]Entry{ .{ .id = "a", .updated_at = 2, .bytes = "A" }, .{ .id = "b", .updated_at = 1, .bytes = "B" } };
    var b = [_]Entry{.{ .id = "m", .updated_at = 2, .bytes = "M" }};
    var p = Page{ .grants = undefined, .filter = undefined, .skip = 1, .left = 5, .total = 3 };
    p.heaps[0].items = &a;
    p.heaps[1].items = &b;
    p.prepare();
    var buf: [orders.capacity]u8 = undefined;
    const batch = p.emit(&buf);
    try std.testing.expectEqualStrings("MB", buf[0..batch.len]);
    try std.testing.expectEqual(0, p.left);
}

test "global offsets across interleaved, skewed and empty runs" {
    const ids = "abcdefgh";
    for (0..256) |mask| {
        var runs: [2][8]Entry = undefined;
        var sizes: [2]usize = .{ 0, 0 };
        for (0..ids.len) |i| {
            const shard = (mask >> @intCast(i)) & 1;
            const id = ids[i..][0..1];
            runs[shard][sizes[shard]] = .{ .bytes = id, .id = id, .updated_at = 0 };
            sizes[shard] += 1;
        }
        for (0..10) |offset| {
            var p = Page{ .grants = undefined, .filter = undefined, .skip = offset, .left = 3, .total = ids.len };
            for (&p.heaps, 0..) |*heap, i| heap.items = runs[i][0..sizes[i]];
            p.prepare();
            var buf: [orders.capacity]u8 = undefined;
            const batch = p.emit(&buf);
            try std.testing.expectEqualStrings(ids[@min(offset, ids.len)..@min(offset + 3, ids.len)], buf[0..batch.len]);
        }
    }
}
