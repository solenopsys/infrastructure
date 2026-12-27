const std = @import("std");
const db = @import("behemoth");

pub fn main(init: std.process.Init) !void {
    var store = db.Store.init(init.gpa);
    defer store.deinit();
    try exercise(&store, init.io, "RAM");
}

pub fn exercise(store: *db.Store, io: std.Io, backing: []const u8) !void {
    const allocator = store.allocator;
    const count = 1_000_000;
    const batch_size = 10_000;
    var split_bytes: [19][8]u8 = undefined;
    var splits: [split_bytes.len][]const u8 = undefined;
    for (&split_bytes, &splits, 1..) |*bytes, *split, i| {
        bytes.* = keyOf(i * 50_000);
        split.* = bytes;
    }
    const started = std.Io.Clock.awake.now(io);
    var kv = try db.KV.create(store, .{ .split_keys = &splits, .shards = 4 });
    const rows = try allocator.alloc(db.KV.Input, batch_size);
    defer allocator.free(rows);
    const keys = try allocator.alloc([8]u8, batch_size);
    defer allocator.free(keys);
    const values = try allocator.alloc([64]u8, batch_size);
    defer allocator.free(values);
    @memset(values, @as([64]u8, @splat(0xa3)));
    for (0..count / batch_size) |batch| {
        for (rows, keys, values, 0..) |*entry, *key, *value, index| {
            key.* = keyOf(batch * batch_size + index);
            @memcpy(value[0..8], key);
            entry.* = .{ .key = key, .value = value };
        }
        try kv.putBatch(rows);
    }
    const loaded = std.Io.Clock.awake.now(io);
    for (0..1000) |index| {
        const key = keyOf((index * 997) % count);
        const value = (try kv.get(allocator, &key)) orelse return error.MissingKey;
        defer allocator.free(value);
        if (value.len != 64 or !std.mem.eql(u8, value[0..8], &key)) return error.BadLookup;
    }
    const looked_up = std.Io.Clock.awake.now(io);

    const lower = keyOf(499_950);
    const upper = keyOf(500_050);
    const Check = struct {
        next: usize = 499_950,
        fn visit(context: ?*anyopaque, _: db.KV.Route, key: []const u8, value: []const u8) db.Error!bool {
            const self: *@This() = @ptrCast(@alignCast(context.?));
            if (value.len != 64 or !std.mem.eql(u8, key, &keyOf(self.next)) or !std.mem.eql(u8, key, value[0..8])) {
                return error.BadFormat;
            }
            self.next += 1;
            return true;
        }
    };
    var check: Check = .{};
    const selected = try kv.scan(.{ .keys = .{ .range = .{ .start = &lower, .end = &upper } } }, &check, Check.visit);
    const selected_at = std.Io.Clock.awake.now(io);
    if (selected.keys != 100 or selected.partitions != 2 or check.next != 500_050) return error.BadRange;

    const single = try kv.countParallel(io, 1, .all);
    const single_at = std.Io.Clock.awake.now(io);
    const parallel = try kv.countParallel(io, 4, .all);
    const parallel_at = std.Io.Clock.awake.now(io);
    if (single.keys != count or parallel.keys != count or parallel.workers != 4) return error.BadCount;
    const prefix = keyOf(499_900);
    const prefixed = try kv.countParallel(io, 4, .{ .prefix = prefix[0..7] });
    if (prefixed.keys != 256) return error.BadPrefix;

    var buffer: [384]u8 = undefined;
    const message = try std.fmt.bufPrint(
        &buffer,
        "KV 1M ({s}): load {d} ms, 1000 point gets {d} us, range of 100 {d} us, full key count (1 / 4 workers) {d} / {d} us\n",
        .{
            backing,
            @divTrunc(started.durationTo(loaded).toNanoseconds(), 1_000_000),
            @divTrunc(loaded.durationTo(looked_up).toNanoseconds(), 1000),
            @divTrunc(looked_up.durationTo(selected_at).toNanoseconds(), 1000),
            @divTrunc(selected_at.durationTo(single_at).toNanoseconds(), 1000),
            @divTrunc(single_at.durationTo(parallel_at).toNanoseconds(), 1000),
        },
    );
    try std.Io.File.stdout().writeStreamingAll(io, message);
    if (store.backing == null) {
        const memory = try std.fmt.bufPrint(&buffer, "{d} MiB of RAM blocks including snapshots\n", .{
            store.stats().bytes / (1024 * 1024),
        });
        try std.Io.File.stdout().writeStreamingAll(io, memory);
    }
}

fn keyOf(value: u64) [8]u8 {
    var key: [8]u8 = undefined;
    std.mem.writeInt(u64, &key, value, .big);
    return key;
}
