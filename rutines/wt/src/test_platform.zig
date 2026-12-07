//! Host services for protocol and IPC tests.
const std = @import("std");

export fn wt_monotonic_ns() i64 {
    return @intCast(std.Io.Clock.awake.now(std.testing.io).toNanoseconds());
}

export fn wt_realtime_seconds() i64 {
    return std.Io.Clock.real.now(std.testing.io).toSeconds();
}

export fn wt_random_bytes(ptr: [*]u8, length: usize) void {
    std.testing.io.random(ptr[0..length]);
}
