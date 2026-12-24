const std = @import("std");
const paint = @import("../render/paint.zig");

/// Compact binary GPU Plugin command opcodes (matching `converged/mechanism.md §4`).
pub const GpuOpcode = enum(u8) {
    clip_push = 1,
    clip_pop = 2,
    draw_quad = 3,
    draw_border = 4,
    draw_text = 5,
    blit_texture = 6,
    present = 7,
};

/// Encodes a platform-independent `DisplayList` into a compact binary GPU command stream
/// transferable to the Revolution GPU Plugin routine via MMU memory block.
pub fn encodeDisplayList(allocator: std.mem.Allocator, list: *const paint.DisplayList) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    for (list.commands.items) |cmd| {
        switch (cmd) {
            .clip_push => |c| {
                try out.append(allocator, @intFromEnum(GpuOpcode.clip_push));
                try appendI32(allocator, &out, c.x);
                try appendI32(allocator, &out, c.y);
                try appendI32(allocator, &out, c.w);
                try appendI32(allocator, &out, c.h);
            },
            .clip_pop => try out.append(allocator, @intFromEnum(GpuOpcode.clip_pop)),
            .fill_rect => |r| {
                try out.append(allocator, @intFromEnum(GpuOpcode.draw_quad));
                try appendI32(allocator, &out, r.x);
                try appendI32(allocator, &out, r.y);
                try appendI32(allocator, &out, r.w);
                try appendI32(allocator, &out, r.h);
                try appendU32(allocator, &out, @bitCast(r.color));
            },
            .stroke_rect => |r| {
                try out.append(allocator, @intFromEnum(GpuOpcode.draw_border));
                try appendI32(allocator, &out, r.x);
                try appendI32(allocator, &out, r.y);
                try appendI32(allocator, &out, r.w);
                try appendI32(allocator, &out, r.h);
                try appendI32(allocator, &out, r.width);
                try appendU32(allocator, &out, @bitCast(r.color));
            },
            .draw_text => |t| {
                try out.append(allocator, @intFromEnum(GpuOpcode.draw_text));
                try appendI32(allocator, &out, t.x);
                try appendI32(allocator, &out, t.y);
                try out.append(allocator, t.scale);
                try appendU32(allocator, &out, @bitCast(t.color));
                try appendU32(allocator, &out, @intCast(t.text.len));
                try out.appendSlice(allocator, t.text);
            },
            .blit_canvas => |b| {
                try out.append(allocator, @intFromEnum(GpuOpcode.blit_texture));
                try appendI32(allocator, &out, b.x);
                try appendI32(allocator, &out, b.y);
                try appendU32(allocator, &out, b.canvas_id);
            },
        }
    }
    try out.append(allocator, @intFromEnum(GpuOpcode.present));
    return out.toOwnedSlice(allocator);
}

fn appendI32(allocator: std.mem.Allocator, out: *std.ArrayList(u8), v: i32) !void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(i32, &buf, v, .little);
    try out.appendSlice(allocator, &buf);
}

fn appendU32(allocator: std.mem.Allocator, out: *std.ArrayList(u8), v: u32) !void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, v, .little);
    try out.appendSlice(allocator, &buf);
}

test "gpu_plugin: encodes DisplayList into compact GPU command buffer ending with present" {
    const gpa = std.testing.allocator;
    const css = @import("../render/css.zig");

    var dl = paint.DisplayList{};
    defer dl.deinit(gpa);
    try dl.commands.append(gpa, .{ .fill_rect = .{ .x = 0, .y = 0, .w = 100, .h = 50, .radius = 0, .color = css.Color.white } });
    try dl.commands.append(gpa, .{ .blit_canvas = .{ .x = 10, .y = 60, .canvas_id = 0 } });

    const bytes = try encodeDisplayList(gpa, &dl);
    defer gpa.free(bytes);

    try std.testing.expectEqual(@intFromEnum(GpuOpcode.draw_quad), bytes[0]);
    try std.testing.expectEqual(@intFromEnum(GpuOpcode.present), bytes[bytes.len - 1]);
}
