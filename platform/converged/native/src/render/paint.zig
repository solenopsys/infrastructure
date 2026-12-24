const std = @import("std");
const dom = @import("dom.zig");
const css = @import("css.zig");
const layout = @import("layout.zig");
const font = @import("font.zig");

pub const ClipRect = struct { x: i32, y: i32, w: i32, h: i32 };

/// Platform-independent DisplayList command (usable by both Software Rasterizer and future GPU Plugin).
pub const DrawCmd = union(enum) {
    clip_push: ClipRect,
    clip_pop: void,
    fill_rect: struct { x: i32, y: i32, w: i32, h: i32, radius: i32, color: css.Color },
    stroke_rect: struct { x: i32, y: i32, w: i32, h: i32, width: i32, color: css.Color },
    draw_text: struct { x: i32, y: i32, text: []const u8, color: css.Color, scale: u8 },
    blit_canvas: struct { x: i32, y: i32, canvas_id: u32 },
};

pub const DisplayList = struct {
    commands: std.ArrayList(DrawCmd) = .empty,

    pub fn deinit(self: *DisplayList, allocator: std.mem.Allocator) void {
        self.commands.deinit(allocator);
    }

    pub fn build(
        self: *DisplayList,
        allocator: std.mem.Allocator,
        tree: *const dom.DomTree,
        styles: []const css.ComputedStyle,
        boxes: []const layout.LayoutBox,
    ) !void {
        self.commands.clearRetainingCapacity();
        if (!tree.body_id.isNone()) {
            try self.emitNode(allocator, tree, styles, boxes, tree.body_id);
        }
    }

    fn emitNode(
        self: *DisplayList,
        allocator: std.mem.Allocator,
        tree: *const dom.DomTree,
        styles: []const css.ComputedStyle,
        boxes: []const layout.LayoutBox,
        id: dom.NodeId,
    ) !void {
        const box = boxes[id.idx()];
        if (!box.visible) return;
        const node = tree.nodeConst(id);
        const style = styles[id.idx()];

        if (style.background.a > 0) {
            try self.commands.append(allocator, .{ .fill_rect = .{
                .x = box.x,
                .y = box.y,
                .w = box.w,
                .h = box.h,
                .radius = style.border_radius,
                .color = style.background,
            } });
        }

        if (style.border_width > 0 and style.border_color.a > 0) {
            try self.commands.append(allocator, .{ .stroke_rect = .{
                .x = box.x,
                .y = box.y,
                .w = box.w,
                .h = box.h,
                .width = style.border_width,
                .color = style.border_color,
            } });
        }

        if (node.tag == .canvas) {
            if (node.canvas_id) |cid| {
                try self.commands.append(allocator, .{ .blit_canvas = .{
                    .x = box.x,
                    .y = box.y,
                    .canvas_id = cid,
                } });
            }
        }

        if (node.text.len > 0) {
            try self.commands.append(allocator, .{ .draw_text = .{
                .x = box.x + style.padding.left,
                .y = box.y + style.padding.top,
                .text = node.text,
                .color = style.color,
                .scale = style.font_scale,
            } });
        }

        const needs_clip = style.overflow != .visible;
        if (needs_clip) {
            try self.commands.append(allocator, .{ .clip_push = .{ .x = box.x, .y = box.y, .w = box.w, .h = box.h } });
        }

        for (node.children.items) |cid| {
            try self.emitNode(allocator, tree, styles, boxes, cid);
        }

        if (needs_clip) {
            try self.commands.append(allocator, .clip_pop);
        }
    }
};

/// RGBA32 pixel surface used both for the main framebuffer and individual `<canvas>` elements.
pub const Surface = struct {
    allocator: std.mem.Allocator,
    width: u32,
    height: u32,
    pixels: []css.Color,
    clip: ?ClipRect = null,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32) !Surface {
        const pixels = try allocator.alloc(css.Color, @as(usize, width) * @as(usize, height));
        @memset(pixels, css.Color.black);
        return .{ .allocator = allocator, .width = width, .height = height, .pixels = pixels };
    }

    pub fn deinit(self: *Surface) void {
        self.allocator.free(self.pixels);
    }

    pub fn clear(self: *Surface, color: css.Color) void {
        @memset(self.pixels, color);
    }

    pub fn putPixel(self: *Surface, x: i32, y: i32, src: css.Color) void {
        if (x < 0 or y < 0 or x >= @as(i32, @intCast(self.width)) or y >= @as(i32, @intCast(self.height))) return;
        if (self.clip) |c| {
            if (x < c.x or y < c.y or x >= c.x + c.w or y >= c.y + c.h) return;
        }
        if (src.a == 0) return;
        const idx = @as(usize, @intCast(y)) * @as(usize, self.width) + @as(usize, @intCast(x));
        if (src.a == 255) {
            self.pixels[idx] = src;
            return;
        }
        const dst = self.pixels[idx];
        const a: u16 = src.a;
        const inv: u16 = 255 - a;
        self.pixels[idx] = .{
            .r = @intCast((@as(u16, src.r) * a + @as(u16, dst.r) * inv) / 255),
            .g = @intCast((@as(u16, src.g) * a + @as(u16, dst.g) * inv) / 255),
            .b = @intCast((@as(u16, src.b) * a + @as(u16, dst.b) * inv) / 255),
            .a = 255,
        };
    }

    pub fn fillRect(self: *Surface, x: i32, y: i32, w: i32, h: i32, color: css.Color) void {
        var py: i32 = y;
        while (py < y + h) : (py += 1) {
            var px: i32 = x;
            while (px < x + w) : (px += 1) {
                self.putPixel(px, py, color);
            }
        }
    }

    pub fn strokeRect(self: *Surface, x: i32, y: i32, w: i32, h: i32, bw: i32, color: css.Color) void {
        self.fillRect(x, y, w, bw, color);
        self.fillRect(x, y + h - bw, w, bw, color);
        self.fillRect(x, y, bw, h, color);
        self.fillRect(x + w - bw, y, bw, h, color);
    }

    /// Bresenham 2D line rasterizer (used by Canvas 2D `lineTo`/`stroke`).
    pub fn drawLine(self: *Surface, x0_in: i32, y0_in: i32, x1: i32, y1: i32, color: css.Color) void {
        var x0 = x0_in;
        var y0 = y0_in;
        const dx: i32 = @intCast(@abs(x1 - x0));
        const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));
        const sx: i32 = if (x0 < x1) 1 else -1;
        const sy: i32 = if (y0 < y1) 1 else -1;
        var err = dx + dy;
        while (true) {
            self.putPixel(x0, y0, color);
            if (x0 == x1 and y0 == y1) break;
            const e2 = 2 * err;
            if (e2 >= dy) {
                err += dy;
                x0 += sx;
            }
            if (e2 <= dx) {
                err += dx;
                y0 += sy;
            }
        }
    }

    pub fn drawText(self: *Surface, x: i32, y: i32, text: []const u8, color: css.Color, scale: u8) void {
        const s: i32 = @max(1, @as(i32, scale));
        var cx = x;
        var it = std.unicode.Utf8View.initUnchecked(text).iterator();
        while (it.nextCodepoint()) |cp| {
            const rows = font.glyphRows(cp);
            for (rows, 0..) |row_bits, ry| {
                for (0..8) |rx| {
                    if ((row_bits & (@as(u8, 0x80) >> @intCast(rx))) != 0) {
                        self.fillRect(cx + @as(i32, @intCast(rx)) * s, y + @as(i32, @intCast(ry)) * 2 * s, s, 2 * s, color);
                    }
                }
            }
            cx += font.glyph_width * s;
        }
    }

    pub fn blit(self: *Surface, dst_x: i32, dst_y: i32, src: *const Surface) void {
        for (0..src.height) |sy| {
            for (0..src.width) |sx| {
                const c = src.pixels[sy * src.width + sx];
                self.putPixel(dst_x + @as(i32, @intCast(sx)), dst_y + @as(i32, @intCast(sy)), c);
            }
        }
    }

    pub fn executeDisplayList(self: *Surface, list: *const DisplayList, canvases: []const Surface) void {
        self.clear(css.Color.rgba(16, 18, 24, 255));
        self.clip = null;
        for (list.commands.items) |cmd| {
            switch (cmd) {
                .clip_push => |c| self.clip = c,
                .clip_pop => self.clip = null,
                .fill_rect => |r| self.fillRect(r.x, r.y, r.w, r.h, r.color),
                .stroke_rect => |r| self.strokeRect(r.x, r.y, r.w, r.h, r.width, r.color),
                .draw_text => |t| self.drawText(t.x, t.y, t.text, t.color, t.scale),
                .blit_canvas => |b| if (b.canvas_id < canvases.len) {
                    self.blit(b.x, b.y, &canvases[b.canvas_id]);
                },
            }
        }
        self.clip = null;
    }

    /// Compute SHA-256 digest of the rendered framebuffer (deterministic visual regression check).
    pub fn frameDigest(self: *const Surface) [32]u8 {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        hasher.update(std.mem.sliceAsBytes(self.pixels));
        var out: [32]u8 = undefined;
        hasher.final(&out);
        return out;
    }

    /// Encode framebuffer as binary PPM (P6) for visual inspection on host.
    pub fn encodePpmAlloc(self: *const Surface, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        var hdr_buf: [64]u8 = undefined;
        const hdr = try std.fmt.bufPrint(&hdr_buf, "P6\n{d} {d}\n255\n", .{ self.width, self.height });
        try out.appendSlice(allocator, hdr);
        try out.ensureUnusedCapacity(allocator, self.pixels.len * 3);
        for (self.pixels) |p| {
            out.appendAssumeCapacity(p.r);
            out.appendAssumeCapacity(p.g);
            out.appendAssumeCapacity(p.b);
        }
        return out.toOwnedSlice(allocator);
    }
};

test "paint: rect, alpha blend, line, text, digest, and PPM export" {
    const gpa = std.testing.allocator;
    var surf = try Surface.init(gpa, 32, 24);
    defer surf.deinit();

    surf.clear(css.Color.black);
    surf.fillRect(2, 2, 10, 10, css.Color.rgba(200, 0, 0, 255));
    // 50% alpha green over red
    surf.putPixel(4, 4, css.Color.rgba(0, 200, 0, 128));
    const blended = surf.pixels[4 * 32 + 4];
    try std.testing.expect(blended.r > 80 and blended.g > 80);

    surf.drawLine(0, 0, 10, 10, css.Color.white);
    try std.testing.expectEqual(css.Color.white, surf.pixels[0]);
    try std.testing.expectEqual(css.Color.white, surf.pixels[10 * 32 + 10]);

    const d1 = surf.frameDigest();
    surf.drawText(1, 1, "OK", css.Color.white, 1);
    const d2 = surf.frameDigest();
    try std.testing.expect(!std.mem.eql(u8, &d1, &d2));

    const ppm = try surf.encodePpmAlloc(gpa);
    defer gpa.free(ppm);
    try std.testing.expect(std.mem.startsWith(u8, ppm, "P6\n32 24\n255\n"));
}
