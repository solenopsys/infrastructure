const std = @import("std");

pub const std_options: std.Options = .{ .logFn = discardLog };

fn discardLog(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

const routine = @import("quic-routine");

export fn quicRoutineHandler(state: *routine.State) *const anyopaque {
    return @ptrCast(state.descriptor(1).handle);
}

export fn quicClientEntry() *const anyopaque {
    return @ptrCast(&routine.connectInto);
}

export fn quicServerEntry() *const anyopaque {
    return @ptrCast(&routine.ConnectionManager.init);
}
