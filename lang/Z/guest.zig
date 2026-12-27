//! Guest ABI: three disjoint, caller-owned buffers. Source has a trailing NUL.
const native = @import("native.zig");
export fn z_compile(source: [*:0]const u8, len: usize, scratch: [*]u8, capacity: usize, code: [*]u8, limit: usize, target_id: usize) callconv(.c) isize {
    const target = @import("std").enums.fromInt(native.Target, target_id) orelse return -1;
    const size = native.compileFor(target, source[0..len :0], scratch[0..capacity], code[0..limit]) catch |err| return switch (err) {
        error.OutOfMemory => -2,
        error.WriteFailed => -3,
        else => -1,
    };
    return @intCast(size);
}
