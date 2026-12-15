const std = @import("std");
const db = @import("behemoth");

pub const capacity = 4096;
pub const quantum = 8;

/// Wire format per row: id length, status length, id, updated_at, status (LE).
pub fn next(bytes: *[]const u8) db.Error!?db.Orders.Order {
    const data = bytes.*;
    if (data.len == 0) return null;
    if (data.len < 12) return error.BadFormat;
    const id: usize = std.mem.readInt(u16, data[0..2], .little);
    const status: usize = std.mem.readInt(u16, data[2..4], .little);
    const end = 12 + id + status;
    if (id == 0 or end > data.len) return error.BadFormat;
    bytes.* = data[end..];
    return .{ .id = data[4..][0..id], .updated_at = std.mem.readInt(u64, data[4 + id ..][0..8], .little), .status = data[12 + id .. end] };
}

pub const Cursor = struct {
    seek_key: [capacity]u8 = undefined,
    len: usize = 0,
    done: bool = false,

    pub fn read(self: *Cursor, table: db.KV, shard: u1, limit: usize, output: *[capacity]u8) db.Error!usize {
        const cut = table.partitioning.middleCut();
        if (cut == null and shard == 1) {
            self.done = true;
            return 0;
        }
        const range: db.KeyRange = .{
            .start = if (self.len != 0) self.seek_key[0..self.len] else if (shard == 1) cut else null,
            .end = if (shard == 0) cut else null,
        };
        var batch = Writer{ .buf = output };
        const n = @min(limit, quantum);
        _ = try table.scan(.{ .keys = .{ .range = range }, .limit = n }, &batch, Writer.append);
        self.done = batch.rows < n and !batch.full;
        if (!self.done) {
            // The smallest byte string strictly after this key also preserves prefix children.
            @memcpy(self.seek_key[0..batch.last.len], batch.last);
            self.seek_key[batch.last.len] = 0;
            self.len = batch.last.len + 1;
        }
        return batch.len;
    }
};

const Writer = struct {
    buf: []u8,
    len: usize = 0,
    rows: usize = 0,
    last: []const u8 = &.{},
    full: bool = false,

    fn append(ptr: ?*anyopaque, _: db.KV.Route, key: []const u8, value: []const u8) db.Error!bool {
        const self: *Writer = @ptrCast(@alignCast(ptr.?));
        if (key.len == 0 or value.len < 8) return error.BadFormat;
        const size = 4 + key.len + value.len;
        const dest = self.buf[self.len..];
        if (size > dest.len) {
            if (self.rows == 0) return error.BlockTooLarge;
            self.full = true;
            return false;
        }
        std.mem.writeInt(u16, dest[0..2], @intCast(key.len), .little);
        std.mem.writeInt(u16, dest[2..4], @intCast(value.len - 8), .little);
        self.last = dest[4..][0..key.len];
        @memcpy(dest[4..][0..key.len], key);
        @memcpy(dest[4 + key.len .. size], value);
        self.len += size;
        self.rows += 1;
        return true;
    }
};

test "batch preserves binary keys and rejects truncated rows" {
    var buf: [16]u8 = undefined;
    var w = Writer{ .buf = &buf };
    try std.testing.expect(try Writer.append(&w, undefined, "a\x00", "\x03\x00\x00\x00\x00\x00\x00\x00ok"));
    try std.testing.expect(!try Writer.append(&w, undefined, "b", "00000000"));
    var bytes: []const u8 = &buf;
    const row = (try next(&bytes)).?;
    try std.testing.expectEqualStrings("a\x00", row.id);
    try std.testing.expectEqual(3, row.updated_at);
    try std.testing.expectEqualStrings("ok", row.status);
    try std.testing.expect(try next(&bytes) == null);
    bytes = buf[0..15];
    try std.testing.expectError(error.BadFormat, next(&bytes));
}

test "cursor resumes after a full byte buffer without skipping prefix descendants" {
    var store = db.Store.init(std.testing.allocator);
    defer store.deinit();
    var table = try db.KV.create(&store, .{});
    const value: [3000]u8 = @splat(0);
    try table.put("a", &value);
    try table.put("a\x00", &value);
    var cursor: Cursor = .{};
    var buf: [capacity]u8 = undefined;
    for ([_][]const u8{ "a", "a\x00" }) |id| {
        var bytes: []const u8 = buf[0..try cursor.read(table, 0, quantum, &buf)];
        try std.testing.expectEqualStrings(id, (try next(&bytes)).?.id);
        try std.testing.expectEqual(0, bytes.len);
    }
    try std.testing.expect(cursor.done);
    var empty: Cursor = .{};
    try std.testing.expectEqual(0, try empty.read(table, 1, quantum, &buf));
    try std.testing.expect(empty.done);
}

/// ID export consists only of a little-endian u16 length and the binary key.
pub fn nextId(bytes: *[]const u8) db.Error!?[]const u8 {
    const input = bytes.*;
    if (input.len == 0) return null;
    if (input.len < 2) return error.BadFormat;
    const n: usize = std.mem.readInt(u16, input[0..2], .little);
    if (n == 0 or n > input.len - 2) return error.BadFormat;
    bytes.* = input[2 + n ..];
    return input[2..][0..n];
}

test "ID projection is length delimited, binary and fails on trailing data" {
    var data: []const u8 = "\x02\x00a\x00\x01\x00z\xff";
    try std.testing.expectEqualStrings("a\x00", (try nextId(&data)).?);
    try std.testing.expectEqualStrings("z", (try nextId(&data)).?);
    try std.testing.expectError(error.BadFormat, nextId(&data));
}
