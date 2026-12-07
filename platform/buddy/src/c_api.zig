const std = @import("std");
const store_mod = @import("store.zig");
const Store = store_mod.Store;

extern "c" fn malloc(size: usize) ?*anyopaque;
extern "c" fn free(ptr: ?*anyopaque) void;

const Handle = struct { store: Store };

pub const Status = enum(c_int) {
    ok = 0,
    invalid_block_size = 1,
    not_found = 2,
    integrity_error = 3,
    io_error = 4,
    not_implemented = 5,
};

export fn buddy_store_open(path: [*:0]const u8, initial_megabytes: u64, out_handle: *?*Handle) c_int {
    out_handle.* = null;
    var store = Store.openFile(std.heap.page_allocator, path, initial_megabytes) catch return @backingInt(Status.io_error);
    const handle = std.heap.c_allocator.create(Handle) catch {
        store.deinit();
        return @backingInt(Status.io_error);
    };
    handle.store = store;
    out_handle.* = handle;
    return @backingInt(Status.ok);
}

export fn buddy_store_close(handle: ?*Handle) void {
    const h = handle orelse return;
    h.store.deinit();
    std.heap.c_allocator.destroy(h);
}

export fn buddy_store_flush(handle: ?*Handle) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    h.store.flush() catch |err| return statusFor(err);
    return @backingInt(Status.ok);
}

export fn buddy_store_put(handle: ?*Handle, bytes: [*]const u8, len: usize, out_hash: *[32]u8) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    const digest = h.store.put(bytes[0..len]) catch |err| return statusFor(err);
    out_hash.* = digest;
    return @backingInt(Status.ok);
}

export fn buddy_store_get(handle: ?*Handle, digest: *const [32]u8, out_bytes: *?[*]u8, out_len: *usize) c_int {
    out_bytes.* = null;
    out_len.* = 0;
    const h = handle orelse return @backingInt(Status.io_error);
    const len = h.store.outputLength(digest.*) orelse return @backingInt(Status.not_found);
    const raw = malloc(len) orelse return @backingInt(Status.io_error);
    const bytes: [*]u8 = @ptrCast(raw);
    const found = h.store.getInto(digest.*, bytes[0..len]) catch |err| {
        free(raw);
        return statusFor(err);
    };
    if (!found) {
        free(raw);
        return @backingInt(Status.not_found);
    }
    out_bytes.* = bytes;
    out_len.* = len;
    return @backingInt(Status.ok);
}

export fn buddy_store_delete(handle: ?*Handle, digest: *const [32]u8) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    const deleted = h.store.delete(digest.*) catch |err| return statusFor(err);
    return if (deleted) @backingInt(Status.ok) else @backingInt(Status.not_found);
}

export fn buddy_store_has(handle: ?*Handle, digest: *const [32]u8, out_has: *bool) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    out_has.* = h.store.has(digest.*);
    return @backingInt(Status.ok);
}

export fn buddy_store_grow(handle: ?*Handle, megabytes: u64) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    h.store.grow(megabytes) catch return @backingInt(Status.io_error);
    return @backingInt(Status.ok);
}

export fn buddy_store_profile_enable(handle: ?*Handle, enabled: bool) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    h.store.enableProfiling(enabled);
    return @backingInt(Status.ok);
}

export fn buddy_store_profile_reset(handle: ?*Handle) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    h.store.resetProfile();
    return @backingInt(Status.ok);
}

export fn buddy_store_profile_snapshot(handle: ?*Handle, out: *store_mod.ProfileStats) c_int {
    const h = handle orelse return @backingInt(Status.io_error);
    out.* = h.store.profile;
    return @backingInt(Status.ok);
}

export fn buddy_buffer_free(ptr: ?[*]u8) void {
    free(if (ptr) |p| @ptrCast(p) else null);
}

fn statusFor(err: anyerror) c_int {
    return switch (err) {
        error.InvalidBlockSize => @backingInt(Status.invalid_block_size),
        error.IntegrityError => @backingInt(Status.integrity_error),
        error.NotFound => @backingInt(Status.not_found),
        else => @backingInt(Status.io_error),
    };
}
