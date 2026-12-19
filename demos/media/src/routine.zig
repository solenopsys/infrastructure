// One reply per command returns ownership of the original block.
const std = @import("std");
const rt = @import("rutineset");
const Gateway = @import("gateway.zig");
const State = @This();
pub const Kind = enum(u16) {
    udp = 0x7800,
    tick,
    call_offer,
    dictation_start,
    dictation_stop,
    provider_answer,
    command,
    hangup,
    complete,
};
pub const Status = enum(u32) { ok, denied, bad_block, bad_command, unknown_call, busy, failed };
pub const Role = enum(u8) { sip, webrtc, policy, llm, recording };
pub const count = @typeInfo(Role).@"enum".field_names.len;
role: Role,
user: *anyopaque,
work: *const fn (*anyopaque, Role, Gateway.Clock, usize) void,
gateway: ?*Gateway,
network: rt.Endpoint,
timer: rt.Endpoint,
signaling: rt.Endpoint,
provider: rt.Endpoint,
clock: Gateway.Clock = .{ .ms = 0, .unix_us = 0 },

pub fn descriptor(s: *State, id: rt.Endpoint) rt.Routine {
    return .{ .endpoint = id, .handle = handle, .user_data = s };
}
pub fn step(s: *State, clock: Gateway.Clock, budget: usize) void {
    if (clock.ms < s.clock.ms or clock.ms > std.math.maxInt(i64) / 2) return;
    s.clock = clock;
    s.work(s.user, s.role, clock, budget);
}
fn field(input: *[]const u8) ![]const u8 {
    if (input.len < 2) return error.BadBlock;
    const n: usize = std.mem.readInt(u16, input.*[0..2], .big);
    if (n > input.len - 2) return error.BadBlock;
    const result = input.*[2..][0..n];
    input.* = input.*[2 + n ..];
    return result;
}
fn dispatch(s: *State, ctx: rt.Context, m: rt.Message) !u32 {
    const kind = std.enums.fromInt(Kind, m.kind) orelse return error.BadCommand;
    if (s.role != .sip and kind != .tick) return error.Denied;
    const owner = switch (kind) {
        .udp => s.network,
        .tick => s.timer,
        .provider_answer => s.provider,
        .complete => return error.BadCommand,
        else => s.signaling,
    };
    if (owner != m.source) return error.Denied;
    const block = ctx.block(m) orelse return error.BadBlock;
    var bytes: []const u8 = block;
    switch (kind) {
        .tick => {
            if (block.len != 16) return error.BadBlock;
            const now = std.mem.readInt(i64, block[0..8], .big);
            if (now < s.clock.ms or now > std.math.maxInt(i64) / 2) return error.BadBlock;
            s.step(.{ .ms = now, .unix_us = std.mem.readInt(i64, block[8..16], .big) }, 128);
        },
        .udp => {
            if (block.len < 8) return error.BadBlock;
            const from: std.Io.net.IpAddress = .{ .ip4 = .{ .bytes = block[0..4].*, .port = std.mem.readInt(u16, block[4..6], .big) } };
            try s.gateway.?.receive(std.mem.readInt(u16, block[6..8], .big), from, block[8..], s.clock);
        },
        .call_offer, .dictation_start => {
            const scope = try field(&bytes);
            const instructions = try field(&bytes);
            return s.gateway.?.browser(scope, bytes, instructions, kind == .dictation_start, s.clock);
        },
        .dictation_stop, .provider_answer, .command, .hangup => {
            const scope = try field(&bytes);
            switch (kind) {
                .dictation_stop => try s.gateway.?.stopDictation(scope, m.connection_id, s.clock.ms),
                .provider_answer => try s.gateway.?.providerAnswer(scope, m.connection_id, m.aux, bytes, s.clock),
                .command => try s.gateway.?.command(scope, m.connection_id, bytes, s.clock.ms),
                .hangup => try s.gateway.?.hangup(scope, m.connection_id),
                else => unreachable,
            }
        },
        .complete => unreachable,
    }
    return m.connection_id;
}
fn handle(ctx: rt.Context, m: rt.Message) rt.Error!void {
    if (m.flags & rt.delivery_error != 0 or m.kind == @backingInt(Kind.complete)) return;
    const s = ctx.data(State);
    var status: Status = .ok;
    const id = s.dispatch(ctx, m) catch |err| blk: {
        status = switch (err) {
            error.Denied => .denied,
            error.BadBlock => .bad_block,
            error.BadCommand => .bad_command,
            error.UnknownCall => .unknown_call,
            error.Busy => .busy,
            else => .failed,
        };
        break :blk m.connection_id;
    };
    try ctx.send(.{ .target = m.source, .kind = @backingInt(Kind.complete), .request_id = m.request_id, .connection_id = id, .block_id = m.block_id, .offset = m.offset, .length = m.length, .status = @backingInt(status) });
}
