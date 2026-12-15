const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const Error = @import("../errors.zig").Error;
const Hash = blocks.Hash;

const name = "catalog.head";
const lock_name = "catalog.lock";
const payload_size = 4 + @sizeOf(Hash);
const record_size = payload_size + @sizeOf(Hash);

/// The directory belongs to one block store. Keep it open while using Head.
pub const Head = struct {
    io: std.Io,
    dir: std.Io.Dir,
    device: ?Device = null,

    pub const Device = struct {
        context: *anyopaque,
        read: *const fn (*anyopaque) Error!?Hash,
        publish: *const fn (*anyopaque, ?Hash, Hash) Error!void,
    };

    pub fn fromDevice(device: Device) Head {
        return .{ .io = undefined, .dir = undefined, .device = device };
    }

    pub fn read(self: Head) Error!?Hash {
        if (self.device) |dev| return dev.read(dev.context);
        if (@import("builtin").os.tag == .freestanding) return error.StorageFailure;
        const file = self.dir.openFile(self.io, name, .{}) catch |failure| switch (failure) {
            error.FileNotFound => return null,
            else => return error.StorageFailure,
        };
        defer file.close(self.io);
        var bytes: [record_size + 1]u8 = undefined;
        const count = file.readPositionalAll(self.io, &bytes, 0) catch return error.StorageFailure;
        if (count != record_size or !std.mem.eql(u8, bytes[0..4], "BHC1")) return error.BadFormat;
        var checksum: Hash = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes[0..payload_size], &checksum, .{});
        if (!std.mem.eql(u8, &checksum, bytes[payload_size..record_size])) return error.BadFormat;
        return bytes[4..payload_size].*;
    }

    /// Call after flushing every block referenced by replacement.
    pub fn publish(self: Head, expected: ?Hash, replacement: Hash) Error!void {
        if (self.device) |dev| return dev.publish(dev.context, expected, replacement);
        if (@import("builtin").os.tag == .freestanding) return error.StorageFailure;
        const locked = self.dir.createFile(self.io, lock_name, .{ .truncate = false, .lock = .exclusive }) catch return error.StorageFailure;
        defer locked.close(self.io);
        if (!equal(try self.read(), expected)) return error.Conflict;

        // Open a real directory descriptor for the final fsync, including
        // when the caller supplied cwd() or a non-iterable directory.
        const dir = self.dir.openDir(self.io, ".", .{ .iterate = true }) catch return error.StorageFailure;
        defer dir.close(self.io);
        var staging = dir.createFileAtomic(self.io, name, .{ .replace = true }) catch return error.StorageFailure;
        defer staging.deinit(self.io);
        var bytes: [record_size]u8 = undefined;
        @memcpy(bytes[0..4], "BHC1");
        @memcpy(bytes[4..payload_size], &replacement);
        std.crypto.hash.sha2.Sha256.hash(bytes[0..payload_size], bytes[payload_size..record_size], .{});
        staging.file.writeStreamingAll(self.io, &bytes) catch return error.StorageFailure;
        staging.file.sync(self.io) catch return error.StorageFailure;
        staging.replace(self.io) catch |failure| switch (failure) {
            error.Canceled => return error.CommitUncertain,
            else => return error.StorageFailure,
        };
        const directory: std.Io.File = .{ .handle = dir.handle, .flags = .{ .nonblocking = false } };
        directory.sync(self.io) catch return error.CommitUncertain;
    }
};

fn equal(a: ?Hash, b: ?Hash) bool {
    if (a) |left| {
        if (b) |right| return std.mem.eql(u8, &left, &right);
        return false;
    }
    return b == null;
}

test "catalog head compares expected generation before replacing durable root" {
    const t = std.testing;
    var dir = t.tmpDir(.{ .iterate = true });
    defer dir.cleanup();
    const head = Head{ .dir = dir.dir, .io = t.io };
    try t.expect(try head.read() == null);
    const a: Hash = @splat(1);
    const b: Hash = @splat(2);
    try head.publish(null, a);
    try t.expectError(error.Conflict, head.publish(null, b));
    try t.expectEqual(a, (try head.read()).?);
    try head.publish(a, b);
    try t.expectEqual(b, (try head.read()).?);
}
