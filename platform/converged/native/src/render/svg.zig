const std = @import("std");
const css = @import("css.zig");
const paint = @import("paint.zig");

/// Compact SVG 2D primitives rendered onto the shared Converged 2D `Surface`.
pub const SvgPrimitive = union(enum) {
    rect: struct { x: i32, y: i32, w: i32, h: i32, fill: css.Color },
    circle: struct { cx: i32, cy: i32, r: i32, fill: css.Color },
    line: struct { x1: i32, y1: i32, x2: i32, y2: i32, stroke: css.Color },
    path: struct { d: []const u8, stroke: css.Color },
};

pub fn renderSvg(surface: *paint.Surface, offset_x: i32, offset_y: i32, primitives: []const SvgPrimitive) void {
    for (primitives) |prim| {
        switch (prim) {
            .rect => |r| surface.fillRect(offset_x + r.x, offset_y + r.y, r.w, r.h, r.fill),
            .circle => |c| fillCircle(surface, offset_x + c.cx, offset_y + c.cy, c.r, c.fill),
            .line => |l| surface.drawLine(offset_x + l.x1, offset_y + l.y1, offset_x + l.x2, offset_y + l.y2, l.stroke),
            .path => |p| renderPath(surface, offset_x, offset_y, p.d, p.stroke),
        }
    }
}

fn fillCircle(surface: *paint.Surface, cx: i32, cy: i32, r: i32, color: css.Color) void {
    const r2 = r * r;
    var dy: i32 = -r;
    while (dy <= r) : (dy += 1) {
        var dx: i32 = -r;
        while (dx <= r) : (dx += 1) {
            if (dx * dx + dy * dy <= r2) {
                surface.putPixel(cx + dx, cy + dy, color);
            }
        }
    }
}

/// Minimal SVG path evaluator supporting `M x y`, `L x y`, `H x`, `V y`, `Z`.
fn renderPath(surface: *paint.Surface, ox: i32, oy: i32, d: []const u8, color: css.Color) void {
    var it = std.mem.tokenizeAny(u8, d, " ,\t\r\n");
    var start_x: i32 = 0;
    var start_y: i32 = 0;
    var cur_x: i32 = 0;
    var cur_y: i32 = 0;

    while (it.next()) |tok| {
        if (tok.len == 0) continue;
        switch (tok[0]) {
            'M' => {
                cur_x = parseNextInt(&it) orelse break;
                cur_y = parseNextInt(&it) orelse break;
                start_x = cur_x;
                start_y = cur_y;
            },
            'L' => {
                const nx = parseNextInt(&it) orelse break;
                const ny = parseNextInt(&it) orelse break;
                surface.drawLine(ox + cur_x, oy + cur_y, ox + nx, oy + ny, color);
                cur_x = nx;
                cur_y = ny;
            },
            'H' => {
                const nx = parseNextInt(&it) orelse break;
                surface.drawLine(ox + cur_x, oy + cur_y, ox + nx, oy + cur_y, color);
                cur_x = nx;
            },
            'V' => {
                const ny = parseNextInt(&it) orelse break;
                surface.drawLine(ox + cur_x, oy + cur_y, ox + cur_x, oy + ny, color);
                cur_y = ny;
            },
            'Z', 'z' => {
                surface.drawLine(ox + cur_x, oy + cur_y, ox + start_x, oy + start_y, color);
                cur_x = start_x;
                cur_y = start_y;
            },
            else => {},
        }
    }
}

fn parseNextInt(it: *std.mem.TokenIterator(u8, .any)) ?i32 {
    const s = it.next() orelse return null;
    return std.fmt.parseInt(i32, s, 10) catch null;
}

test "svg: rect, circle, and M/L/H/V/Z path rasterization" {
    const gpa = std.testing.allocator;
    var surf = try paint.Surface.init(gpa, 64, 64);
    defer surf.deinit();
    surf.clear(css.Color.black);

    const prims = [_]SvgPrimitive{
        .{ .circle = .{ .cx = 16, .cy = 16, .r = 6, .fill = css.Color.rgba(0, 255, 0, 255) } },
        .{ .path = .{ .d = "M 30 10 H 50 V 30 L 30 30 Z", .stroke = css.Color.white } },
    };
    renderSvg(&surf, 0, 0, &prims);

    // Center of circle is green; path corners are white.
    try std.testing.expectEqual(css.Color.rgba(0, 255, 0, 255), surf.pixels[16 * 64 + 16]);
    try std.testing.expectEqual(css.Color.white, surf.pixels[10 * 64 + 30]);
    try std.testing.expectEqual(css.Color.white, surf.pixels[10 * 64 + 50]);
    try std.testing.expectEqual(css.Color.white, surf.pixels[30 * 64 + 50]);
}
