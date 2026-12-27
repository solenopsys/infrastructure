const std = @import("std");
const db = @import("behemoth");
const buddy = @import("buddy");

/// The supplied Buddy store must remain open for the lifetime of the backing.
pub fn backing(store: *buddy.Store) db.BlockBacking {
    return .{ .context = store, .read = read, .write_many = writeMany, .flush = flush };
}

fn read(context: *anyopaque, allocator: std.mem.Allocator, address: db.Hash) db.Error!?[]u8 {
    const store: *buddy.Store = @ptrCast(@alignCast(context));
    const size = store.outputLength(address) orelse return null;
    const bytes = try allocator.alloc(u8, size);
    errdefer allocator.free(bytes);
    const found = store.getInto(address, bytes) catch return error.StorageFailure;
    if (!found) {
        allocator.free(bytes);
        return null;
    }
    return bytes;
}

fn writeMany(context: *anyopaque, payloads: []const []const u8, expected: []const db.Hash) db.Error!void {
    const store: *buddy.Store = @ptrCast(@alignCast(context));
    const actual = try store.allocator.alloc(db.Hash, expected.len);
    defer store.allocator.free(actual);
    store.putMany(payloads, actual) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.StorageFailure,
    };
    for (actual, expected) |hash, wanted| {
        if (!std.mem.eql(u8, &hash, &wanted)) return error.BadFormat;
    }
}

fn flush(context: *anyopaque) db.Error!void {
    const store: *buddy.Store = @ptrCast(@alignCast(context));
    store.flush() catch return error.StorageFailure;
}

test "Buddy backing distinguishes a missing address and verifies the requested hash" {
    const t = std.testing;
    var tmp = t.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const name = try std.fmt.bufPrint(buf[0 .. buf.len - 1], "/proc/self/fd/{d}/adapter.buddy", .{tmp.dir.handle});
    buf[name.len] = 0;
    const path = buf[0..name.len :0];
    var file = try buddy.Store.openFile(t.allocator, path, 16);
    defer file.deinit();
    const api = backing(&file);
    const absent: db.Hash = @splat(0);
    try t.expect(try api.read(api.context, t.allocator, absent) == null);
    const block: [4096]u8 = @splat(1);
    try t.expectError(error.BadFormat, api.write_many(api.context, &.{&block}, &.{absent}));
}
