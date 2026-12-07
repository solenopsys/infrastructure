const std = @import("std");
const Store = @import("store.zig").Store;

extern "c" fn mkstemp(template: [*:0]u8) c_int;
extern "c" fn close(fd: c_int) c_int;
extern "c" fn unlink(path: [*:0]const u8) c_int;
extern "c" fn clock_gettime(clock_id: c_int, ts: *Timespec) c_int;
const Timespec = extern struct { sec: i64, nsec: i64 };

pub fn main() !void {
    var path = "/tmp/buddy-mvp-bench-XXXXXX".* ++ [_:0]u8{0};
    const fd = mkstemp(&path);
    if (fd < 0) return error.TempFileFailed;
    _ = close(fd);
    defer _ = unlink(&path);

    const allocator = std.heap.page_allocator;
    var store = try Store.openFile(allocator, &path, 8);
    defer store.deinit();
    const count = 129;
    const hashes = try allocator.alloc([32]u8, count);
    defer allocator.free(hashes);
    const class_counts = [_]usize{ 64, 32, 16, 8, 4, 2, 1, 1, 1 };

    var started = nowNs();
    var item: usize = 0;
    for (class_counts, 0..) |amount, size_class| {
        const size: usize = @intCast(@as(u64, 4096) << @intCast(size_class));
        for (0..amount) |ordinal| {
            const payload = try allocator.alloc(u8, size);
            defer allocator.free(payload);
            fillBlock(payload, item + ordinal * 1000 + 1);
            hashes[item] = try store.put(payload);
            item += 1;
        }
    }
    const put_ns = nowNs() - started;
    started = nowNs();
    for (hashes) |hash| {
        const bytes = (try store.get(hash)).?;
        allocator.free(bytes);
    }
    const get_ns = nowNs() - started;
    started = nowNs();
    for (hashes) |hash| _ = try store.delete(hash);
    const delete_ns = nowNs() - started;
    try store.flush();
    started = nowNs();
    store.deinit();
    store = try Store.openFile(allocator, &path, 8);
    const reopen_ns = nowNs() - started;
    std.debug.print("{d} full blocks across 4 KiB..1 MiB: put {d} us ({d:.0} ops/s), get {d} us ({d:.0} ops/s), delete {d} us ({d:.0} ops/s), reopen {d} us\n", .{
        count,
        @divTrunc(put_ns, 1000),
        129_000_000_000.0 / @as(f64, @floatFromInt(put_ns)),
        @divTrunc(get_ns, 1000),
        129_000_000_000.0 / @as(f64, @floatFromInt(get_ns)),
        @divTrunc(delete_ns, 1000),
        129_000_000_000.0 / @as(f64, @floatFromInt(delete_ns)),
        @divTrunc(reopen_ns, 1000),
    });
}

fn fillBlock(bytes: []u8, seed: usize) void {
    var state: u64 = @intCast(seed +% 0x9e3779b9);
    for (bytes) |*byte| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        byte.* = @truncate(state >> 24);
    }
}

fn nowNs() i64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(1, &ts);
    return ts.sec * 1_000_000_000 + ts.nsec;
}
