const reactor = @import("revolution-abi").reactor;
pub const Message = reactor.Message;
pub const Status = reactor.Status;

pub fn setI64Pair(message: *Message, a: i64, b: i64) void {
    @memcpy(message.payload[0..8], std.mem.asBytes(&a));
    @memcpy(message.payload[8..16], std.mem.asBytes(&b));
}

pub fn getI64Pair(message: *const Message) [2]i64 {
    return .{
        @as(*align(1) const i64, @ptrCast(&message.payload[0])).*,
        @as(*align(1) const i64, @ptrCast(&message.payload[8])).*,
    };
}

const std = @import("std");
