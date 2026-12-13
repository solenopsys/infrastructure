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

/// Persistent resource request, in little-endian page units. Owner handles are
/// assigned at runtime and are deliberately absent from this record.
pub const Grant = extern struct {
    cpus: u64,
    first_page: u64,
    pages: u64,
    devices: u64 = 0,
    rights: u32 = 0,
    delegate: u32 = 0,

    pub const spawn: u32 = 1;
    pub const route: u32 = 2;
    pub const share: u32 = 4;
    pub const all: u32 = spawn | route | share;
};

/// A domain port is bound to one Owner instance. A source is always stamped
/// by the sender's Owner. The last 16 bytes are operation-specific.
pub const Command = extern struct {
    source: u32 = 0,
    target: u32,
    request: u32,
    operation: u16,
    flags: u16 = 0,
    payload: [16]u8 = @splat(0),
};
pub const Segment = extern struct { handle: u64, offset: u32, length: u32 };
comptime {
    if (@sizeOf(Command) != 32 or @offsetOf(Command, "payload") != 16 or
        @sizeOf(Segment) != 16 or @sizeOf(Grant) != 40) @compileError("Owner ABI layout changed");
}
