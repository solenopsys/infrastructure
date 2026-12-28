//! One immutable uint column per fragment. Only content hashes and little
//! endian numbers cross the transport. Each worker owns a separate Store.
const std = @import("std");
const db = @import("behemoth");
const rt = @import("rutineset");

pub const header = 56;
pub const packet = header + db.min_block_size;
pub const reply_size = header + 16;
pub const Plan = struct {
    hash: db.Hash,
    rows: u32,
    minimum: u64,
    branch: u32,
    attempt: u32 = 0,
    accepted: bool = false,

    pub fn select(self: *Plan, workers: []const *db.Store, available: []const bool) !usize {
        if (workers.len != available.len or self.accepted) return error.InvalidPlan;
        for (workers, available, 0..) |s, up, i| {
            if (up and s.blocks.contains(self.hash)) {
                self.attempt = try std.math.add(u32, self.attempt, 1);
                return i;
            }
        }
        return error.MissingBlock;
    }
    fn encode(self: Plan, out: *[header]u8) void {
        @memcpy(out[0..4], "BHF1");
        @memcpy(out[4..36], &self.hash);
        std.mem.writeInt(u32, out[36..40], self.rows, .little);
        std.mem.writeInt(u64, out[40..48], self.minimum, .little);
        std.mem.writeInt(u32, out[48..52], self.branch, .little);
        std.mem.writeInt(u32, out[52..56], self.attempt, .little);
    }
    pub fn send(self: Plan, store: *db.Store, out: *[packet]u8) !void {
        self.encode(out[0..header]);
        const bytes = try store.raw(self.hash);
        if (bytes.len != db.min_block_size) return error.BlockTooLarge;
        @memcpy(out[header..], bytes);
    }
    pub fn merge(self: *Plan, data: *const [reply_size]u8, total: *Total) !bool {
        var expected: [header]u8 = undefined;
        self.encode(&expected);
        if (self.accepted or !std.mem.eql(u8, &expected, data[0..header])) return false;
        const n = std.mem.readInt(u64, data[header..][0..8], .little);
        if (n > self.rows) return error.BadFormat;
        total.* = .{ .count = try std.math.add(u64, total.count, n), .sum = try std.math.add(u64, total.sum, std.mem.readInt(u64, data[header + 8 ..], .little)) };
        self.accepted = true;
        return true;
    }
};
pub const Total = struct { count: u64 = 0, sum: u64 = 0 };

pub const Worker = struct {
    store: *db.Store,
    column: db.ColumnBlock.Column,
    prefix: [header]u8,
    result: Total = .{},
    cursor: usize = 0,
    done: bool = false,

    pub fn open(store: *db.Store, bytes: []const u8) !Worker {
        if ((bytes.len != header and bytes.len != packet) or !std.mem.eql(u8, bytes[0..4], "BHF1")) return error.BadFormat;
        const hash = bytes[4..36].*;
        if (bytes.len == packet) {
            var digest: db.Hash = undefined;
            std.crypto.hash.sha2.Sha256.hash(bytes[header..], &digest, .{});
            if (!std.mem.eql(u8, &hash, &digest)) return error.BadFormat;
            const block = bytes[header..];
            const size = std.mem.readInt(u32, block[8..12], .little);
            if (size > block.len - 12) return error.BadFormat;
            const added = try store.put(.column, block[12..][0..size]);
            if (!std.mem.eql(u8, &added, &hash)) return error.BadFormat;
        }
        const raw = try store.payload(.column, hash);
        if (raw.len == 0 or raw[0] != 0) return error.BadFormat;
        const n = std.mem.readInt(u32, bytes[36..40], .little);
        if (n > db.min_block_size / 8) return error.BadFormat;
        return .{ .store = store, .prefix = bytes[0..header].*, .column = try db.ColumnBlock.decodeColumn(.uint, n, raw[1..]) };
    }

    pub fn start(self: *Worker, runtime: *rt.Runtime) !void {
        try runtime.init(&.{.{ .id = 90, .autostart = true, .routines = &.{.{ .endpoint = 90, .notify_start = true, .handle = step }} }}, .trusted, self);
    }
    fn step(ctx: rt.Context, _: rt.Message) rt.Error!void {
        const self = ctx.data(Worker);
        const end = @min(self.column.count, self.cursor + 8);
        const minimum = std.mem.readInt(u64, self.prefix[40..48], .little);
        while (self.cursor < end) : (self.cursor += 1) {
            const v = self.column.get(self.cursor) catch return error.InvalidConfiguration;
            if (v == .null_value or v.uint < minimum) continue;
            self.result.count += 1;
            self.result.sum = std.math.add(u64, self.result.sum, v.uint) catch return error.InvalidConfiguration;
        }
        self.done = self.cursor == self.column.count;
        if (!self.done) try ctx.send(.{ .target = 90, .kind = 1 });
    }
    pub fn reply(self: *Worker) ![reply_size]u8 {
        if (!self.done) return error.Incomplete;
        var out: [reply_size]u8 = undefined;
        @memcpy(out[0..header], &self.prefix);
        std.mem.writeInt(u64, out[header..][0..8], self.result.count, .little);
        std.mem.writeInt(u64, out[header + 8 ..], self.result.sum, .little);
        return out;
    }
};

pub fn sample(store: *db.Store) !Plan {
    var values: [64]db.Value = undefined;
    for (&values, 0..) |*v, i| v.* = .{ .uint = i };
    return .{ .hash = try db.ColumnBlock.saveColumn(store, store.allocator, .uint, &values), .minimum = 60, .rows = values.len, .branch = 1 };
}

test "two independent runtimes replay interrupted branch only on the pinned copy" {
    const t = std.testing;
    var a = db.Store.init(t.allocator);
    defer a.deinit();
    var b = db.Store.init(t.allocator);
    defer b.deinit();
    var plan = try sample(&a);
    const stores = [_]*db.Store{ &b, &a };
    try t.expectEqual(1, try plan.select(&stores, &.{ true, true }));
    var wire: [packet]u8 = undefined;
    try plan.send(&a, &wire);
    var first = try Worker.open(&a, wire[0..header]);
    var runtime: rt.Runtime = undefined;
    try first.start(&runtime);
    try runtime.tick();
    try t.expectError(error.Incomplete, first.reply());
    try t.expectError(error.MissingBlock, plan.select(&stores, &.{ true, false }));
    wire[header + 40] ^= 1;
    try t.expectError(error.BadFormat, Worker.open(&b, &wire));
    wire[header + 40] ^= 1;
    _ = try Worker.open(&b, &wire);
    try t.expectEqual(0, try plan.select(&stores, &.{ true, false }));
    plan.encode(wire[0..header]);
    var second = try Worker.open(&b, wire[0..header]);
    var backup: rt.Runtime = undefined;
    try second.start(&backup);
    while (!second.done) try backup.tick();
    var total: Total = .{};
    const result = try second.reply();
    while (!first.done) try runtime.tick();
    try t.expect(!try plan.merge(&try first.reply(), &total));
    try t.expect(try plan.merge(&result, &total));
    try t.expect(!try plan.merge(&result, &total));
    try t.expectEqual(4, total.count);
    try t.expectEqual(246, total.sum);
    try t.expectEqual(4152, wire.len);
    try t.expectEqual(128, header + result.len);
}
