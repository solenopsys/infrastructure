const std = @import("std");
const rt = @import("rutineset");

/// Target platform services reachable from Converged Surfaces via NativeRPC over Revolution IPC.
pub const TargetService = enum(rt.Endpoint) {
    detonation = 20,
    expansion = 30,
    evolution = 40,
    behemoth = 60,
};

pub const rpc_call_kind: u16 = 0x900;
pub const rpc_reply_kind: u16 = 0x901;

pub const RpcHeader = extern struct {
    request_id: u32,
    method_hash: u32,
    payload_len: u32,
    status: u32 = 0,
};

comptime {
    if (@sizeOf(RpcHeader) != 16) @compileError("NativeRPC RpcHeader must be 16 bytes");
}

pub fn methodHash(method: []const u8) u32 {
    return @truncate(std.hash.Wyhash.hash(0, method));
}

/// Sends a NativeRPC call over Revolution IPC ring (`rt.Context`) with a correlating `request_id`.
pub fn sendRpcCall(
    context: rt.Context,
    target: TargetService,
    request_id: u32,
    method: []const u8,
    arg_aux: u32,
) rt.Error!void {
    try context.send(.{
        .target = @backingInt(target),
        .kind = rpc_call_kind,
        .request_id = request_id,
        .connection_id = methodHash(method),
        .aux = arg_aux,
    });
}

test "native_rpc: correlates request and reply over Revolution rt.Runtime" {
    const ui_ep: rt.Endpoint = 1;
    const S = struct {
        const St = extern struct {
            last_req: u32 = 0,
            last_val: u32 = 0,
        };
        fn handleBehemoth(ctx: rt.Context, msg: rt.Message) rt.Error!void {
            if (msg.kind != rpc_call_kind) return;
            try ctx.send(.{
                .target = msg.source,
                .kind = rpc_reply_kind,
                .request_id = msg.request_id,
                .aux = msg.aux * 2,
            });
        }
        fn handleUi(ctx: rt.Context, msg: rt.Message) rt.Error!void {
            if (msg.kind != rpc_reply_kind) return;
            const st = ctx.data(St);
            st.last_req = msg.request_id;
            st.last_val = msg.aux;
        }
    };

    const sets = [_]rt.RutineSet{
        .{ .id = ui_ep, .autostart = true, .routines = &.{.{ .endpoint = ui_ep, .handle = S.handleUi }} },
        .{ .id = @backingInt(TargetService.behemoth), .autostart = true, .routines = &.{.{ .endpoint = @backingInt(TargetService.behemoth), .handle = S.handleBehemoth }} },
    };

    var runtime: rt.Runtime = .{};
    var st: S.St = .{};
    try runtime.init(&sets, .trusted, &st);

    const ctx: rt.Context = .{ .runtime = &runtime, .routine = runtime.findRoutine(ui_ep).? };
    try sendRpcCall(ctx, .behemoth, 77, "entity.get", 21);

    for (0..4) |_| try runtime.tick();

    try std.testing.expectEqual(@as(u32, 77), st.last_req);
    try std.testing.expectEqual(@as(u32, 42), st.last_val);
}
