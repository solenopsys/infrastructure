const std = @import("std");
const ipc = @import("ipc_abi");
const abi = @import("sql_abi");
const runtime = @import("sql_runtime");
const frontend = @import("sql_frontend");
const client = @import("sql_client");

pub fn main() void {
    var bus: runtime.Bus = .{};
    var block: [512]u8 align(16) = @splat(0);

    if (!ipc.register(&bus.router, ipc.Program.sql_client)) @panic("register SQL client");
    if (!ipc.registerBlock(&bus.router, 1, ipc.Program.sql_client, &block, block.len)) @panic("register request block");

    const request: *align(1) abi.TokenizeRequest = @ptrCast(&block);
    request.* = .{
        .magic = abi.tokenize_magic,
        .sql_offset = 32,
        .sql_length = 10,
        .token_offset = 64,
        .token_capacity = 32,
    };
    @memcpy(block[32..42], "select 42;");

    _ = frontend.microcore_entry(@ptrCast(&bus), @sizeOf(runtime.Bus)); // register service mailbox
    if (!client.submitTokenize(&bus.router, 1, block.len, 0x51)) @panic("submit SQL request");
    ipc.dispatch(&bus.router, ipc.queue_capacity);
    _ = frontend.microcore_entry(@ptrCast(&bus), @sizeOf(runtime.Bus));
    ipc.dispatch(&bus.router, ipc.queue_capacity);

    const completion = client.receiveTokenizeCompletion(&bus.router) orelse @panic("missing SQL completion");
    const returned = ipc.getBlock(&bus.router, completion.block_id, ipc.Program.sql_client, 0, block.len) orelse @panic("request block not returned");
    const result: *align(1) const abi.TokenizeRequest = @ptrCast(returned.ptr);
    if (completion.request_id != 0x51 or completion.status != .ok or result.token_count == 0) @panic("SQL tokenize failed");

    const tokens: [*]align(@alignOf(abi.TokenRecord)) const abi.TokenRecord = @ptrCast(@alignCast(returned.ptr + result.token_offset));
    std.debug.print("SQL IPC PASS tokens={d} first_kind={d} block_owner={d}\n", .{
        result.token_count,
        tokens[0].kind,
        bus.router.blocks[0].owner,
    });
}
