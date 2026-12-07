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
