const std = @import("std");

pub fn render(writer: *std.Io.Writer, current: u64, total: u64, width: usize) !void {
    var filled: usize = 0;
    var percentage: u64 = 0;
    if (total > 0) {
        const ratio = @as(f64, @floatFromInt(@min(current, total))) / @as(f64, @floatFromInt(total));
        filled = @intFromFloat(ratio * @as(f64, @floatFromInt(width)));
        percentage = @intFromFloat(ratio * 100);
    }
    try writer.writeByte('[');
    for (0..width) |index| try writer.writeByte(if (index < filled) '=' else ' ');
    try writer.writeByte(']');
    if (total > 0) try writer.print(" {d}%", .{percentage});
}
