//! ABI supplied by the embedding runtime. The QUIC core never opens a
//! socket, reads a file or obtains time or entropy from a host kernel.
const std = @import("std");
const builtin = @import("builtin");

extern fn wt_monotonic_ns() i64;
extern fn wt_realtime_seconds() i64;
extern fn wt_random_bytes([*]u8, usize) void;

pub var test_clock: if (builtin.is_test) ?i64 else void = if (builtin.is_test) null else {};

pub fn nanoTimestamp() i64 {
    if (builtin.is_test) if (test_clock) |now| return now;
    return wt_monotonic_ns();
}

pub fn realtimeSeconds() i64 {
    return wt_realtime_seconds();
}

pub fn randomBytes(bytes: []u8) void {
    wt_random_bytes(bytes.ptr, bytes.len);
}

pub fn randomInt(comptime T: type) T {
    var bytes: [@sizeOf(T)]u8 = undefined;
    randomBytes(&bytes);
    return std.mem.readInt(T, &bytes, .little);
}
