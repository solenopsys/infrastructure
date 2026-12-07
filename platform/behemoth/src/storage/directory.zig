const std = @import("std");
const Hash = @import("blocks.zig").Hash;
const Error = @import("../errors.zig").Error;

pub const Route = struct {
    partition: u64,
    shard: u32,
};

pub fn route(shards: u32, id: u64) Route {
    return .{ .partition = id, .shard = @intCast(id % shards) };
}

pub fn keyFor(id: u64) [8]u8 {
    var key: [8]u8 = undefined;
    std.mem.writeInt(u64, &key, id, .big);
    return key;
}

pub fn readKey(bytes: []const u8) Error!u64 {
    if (bytes.len != 8) return error.BadFormat;
    return std.mem.readInt(u64, bytes[0..8], .big);
}

pub fn readHash(bytes: []const u8) Error!Hash {
    if (bytes.len != @sizeOf(Hash)) return error.BadFormat;
    return bytes[0..@sizeOf(Hash)].*;
}
