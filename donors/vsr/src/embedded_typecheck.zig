const std = @import("std");
const vsr = @import("vsr");

export fn embedded_open(node: *vsr.embedded.Node, allocator: *const std.mem.Allocator, options: *const vsr.embedded.Node.Options) bool {
    node.open(allocator.*, options.*) catch return false;
    return true;
}

export fn embedded_tick(node: *vsr.embedded.Node, data: [*]const u8, size: usize) void {
    node.replica.message_bus.receive(data[0..size]);
    node.tick();
}

export fn embedded_close(node: *vsr.embedded.Node, allocator: *const std.mem.Allocator) void {
    node.deinit(allocator.*);
}

pub const std_options: std.Options = .{ .logFn = discardLog };

fn discardLog(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

pub const panic = std.debug.FullPanic(stop);

fn stop(_: []const u8, _: ?usize) noreturn {
    @trap();
}
