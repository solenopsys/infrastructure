pub const ProcessId = u32;
pub const Rights = packed struct(u8) {
    spawn: bool = false,
    manage_children: bool = false,
    inspect: bool = false,
    set_weight: bool = false,
    _reserved: u4 = 0,
};

pub const Stats = extern struct {
    processes: u32 = 0,
    memory_bytes: u64 = 0,
    cpu_ticks: u64 = 0,
};

pub const Lifecycle = enum(u8) { start = 1, stop = 2 };

pub fn check(comptime T: type) void {
    const start: *const fn (*T, @import("root.zig").rutine_set.Id) @import("root.zig").Error!void = T.start;
    const stop: @TypeOf(start) = T.stop;
    const running: *const fn (*const T, @import("root.zig").rutine_set.Id) bool = T.isRunning;
    const install_images: *const fn (*T, []const @import("root.zig").rutine_set.Image) @import("root.zig").Error!void = T.installImages;
    _ = .{ start, stop, running, install_images };
}
