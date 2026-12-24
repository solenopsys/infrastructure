//! Exercise the same Owner endpoints for a write and a cold read.
const std = @import("std");
const ipc = @import("ipc_abi");
const rt = @import("rutineset");
const Service = @import("../buddy_service.zig").Service;

const client = 0xfffc;
const block_id = 0xfffb;
const payload_size = 1024 * 1024;

pub fn check(driver: rt.NativeImage, base_lba: u32, workspace: []u8) ![]const u8 {
    var memory = std.heap.FixedBufferAllocator.init(workspace);
    const block = try memory.allocator().alignedAlloc(u8, .fromByteUnits(4096), payload_size);
    var service: Service = .{ .allocator = memory.allocator(), .base_lba = base_lba, .page_client = client };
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
    @memset(block, 0x5a);
    @memcpy(block[0..marker.len], marker);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(block, &digest, .{});
    service.page_hash = digest;
    const request: ipc.Message = .{
        .source = client,
        .target = ipc.Program.buddy,
        .kind = ipc.Kind.buddy_page_get,
        .request_id = 1,
        .block_id = block_id,
        .length = @intCast(block.len),
    };
    @memset(block, 0);
    const reply = try command(&owner, request);
    if (ipc.getBlock(&owner.bus, block_id, client, 0, payload_size) == null) return error.BlockRegistration;
    if (reply.status == 0) {
        if (!std.mem.eql(u8, block[0..marker.len], marker) or
            !std.mem.allEqual(u8, block[marker.len..], 0x5a)) return error.BuddyContentMismatch;
        return "[revolution] OWNER BUDDY RESTART PASS\r\n";
    }
    if (reply.status != ipc.Kind.buddy_not_found) return error.BuddyReadFailed;
    @memset(block, 0x5a);
    @memcpy(block[0..marker.len], marker);
    var put = request;
    put.kind = ipc.Kind.buddy_page_put;
    put.request_id = 2;
    const written = try command(&owner, put);
    if (written.status != 0 or !std.mem.eql(u8, &service.page_hash, &digest)) return error.BuddyWriteFailed;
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
