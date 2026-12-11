//! Exercise the same Owner endpoints for a write and a cold read.
const std = @import("std");
const ipc = @import("ipc_abi");
const rt = @import("rutineset");
const Service = @import("buddy_service.zig").Service;

const client = 0xfffc;
const block_id = 0xfffb;
const payload_size = 1024 * 1024;

pub fn check(driver: rt.NativeImage, base_lba: u32, workspace: []u8) ![]const u8 {
    var memory = std.heap.FixedBufferAllocator.init(workspace);
    const block = try memory.allocator().alloc(u8, 32 + payload_size);
    var service: Service = .{ .allocator = memory.allocator(), .base_lba = base_lba };
    defer service.deinit();
    var unused: u8 = 0;
    var owner: rt.Runtime = .{};
    try owner.init(&.{.{
        .id = ipc.Program.buddy,
        .autostart = true,
        .routines = &.{service.routine()},
    }}, .trusted, &unused);
    try owner.installImages(&.{driver});
    if (!ipc.register(&owner.bus, client)) return error.ClientRegistration;
    if (!ipc.registerBlock(&owner.bus, block_id, client, block.ptr, @intCast(block.len))) return error.BlockRegistration;
    const marker = "Revolution Owner Buddy persistence";
    @memset(block[32..], 0x5a);
    @memcpy(block[32..][0..marker.len], marker);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(block[32..], &digest, .{});
    block[0..32].* = digest;
    const request: ipc.Message = .{
        .source = client,
        .target = ipc.Program.buddy,
        .kind = ipc.Kind.buddy_get,
        .request_id = 1,
        .block_id = block_id,
        .length = @intCast(block.len),
    };
    const reply = try command(&owner, request);
    if (reply.status == 0) {
        if (!std.mem.eql(u8, block[32..][0..marker.len], marker) or
            !std.mem.allEqual(u8, block[32 + marker.len ..], 0x5a)) return error.BuddyContentMismatch;
        return "[revolution] OWNER BUDDY RESTART PASS\r\n";
    }
    if (reply.status != ipc.Kind.buddy_not_found) return error.BuddyReadFailed;
    var put = request;
    put.kind = ipc.Kind.buddy_put;
    put.request_id = 2;
    const written = try command(&owner, put);
    if (written.status != 0 or !std.mem.eql(u8, block[0..32], &digest)) return error.BuddyWriteFailed;
    return "[revolution] OWNER BUDDY WRITE+FLUSH PASS\r\n";
}

fn command(owner: *rt.Runtime, message: ipc.Message) !ipc.Message {
    if (!ipc.send(&owner.bus, message)) return error.OwnerQueue;
    for (0..16) |_| {
        try owner.tick();
        if (ipc.receiveReply(&owner.bus, client, ipc.Program.buddy, message.request_id, ipc.Kind.buddy_complete)) |reply|
            return reply;
    }
    return error.OwnerReply;
}
