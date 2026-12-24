const std = @import("std");
pub const dom = @import("render/dom.zig");
pub const css = @import("render/css.zig");
pub const font = @import("render/font.zig");
pub const layout = @import("render/layout.zig");
pub const paint = @import("render/paint.zig");
pub const script = @import("runtime/script.zig");
pub const rutines = @import("runtime/rutines.zig");
pub const virtio_gpu = @import("gpu/virtio_gpu.zig");
pub const virtio_input = @import("input/virtio_input.zig");
pub const input_state = @import("input/input_state.zig");
pub const svg = @import("render/svg.zig");
pub const native_rpc = @import("runtime/native_rpc.zig");
pub const gpu_plugin = @import("gpu/gpu_plugin.zig");
pub const validator = @import("runtime/validator.zig");

/// High-level Converged Native UI engine combining DOM, CSS, Flex Layout, DisplayList,
/// Software 2D Rasterizer, Canvas 2D, and `zRun` JS execution.
pub const UiEngine = struct {
    allocator: std.mem.Allocator,
    tree: dom.DomTree,
    stylesheet: css.Stylesheet,
    display_list: paint.DisplayList = .{},
    framebuffer: paint.Surface,
    canvases: std.ArrayList(paint.Surface) = .empty,
    styles: []css.ComputedStyle = &.{},
    boxes: []layout.LayoutBox = &.{},

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32) !UiEngine {
        var tree = try dom.DomTree.init(allocator);
        errdefer tree.deinit();
        var fb = try paint.Surface.init(allocator, width, height);
        errdefer fb.deinit();
        return .{
            .allocator = allocator,
            .tree = tree,
            .stylesheet = css.Stylesheet.init(allocator),
            .framebuffer = fb,
        };
    }

    pub fn deinit(self: *UiEngine) void {
        if (self.styles.len > 0) self.allocator.free(self.styles);
        if (self.boxes.len > 0) self.allocator.free(self.boxes);
        for (self.canvases.items) |*c| c.deinit();
        self.canvases.deinit(self.allocator);
        self.display_list.deinit(self.allocator);
        self.framebuffer.deinit();
        self.stylesheet.deinit();
        self.tree.deinit();
    }

    pub fn setCss(self: *UiEngine, css_text: []const u8) !void {
        try self.stylesheet.parse(css_text);
        self.tree.markDirty();
    }

    pub fn runJs(self: *UiEngine, js_source: []const u8) !void {
        var host = script.ScriptHost{
            .allocator = self.allocator,
            .tree = &self.tree,
            .canvases = &self.canvases,
        };
        try host.runScript(js_source);
    }

    /// Recompute dirty style/layout/DisplayList and rasterize into `self.framebuffer`.
    pub fn renderFrame(self: *UiEngine) !void {
        if (self.tree.style_dirty) {
            if (self.styles.len > 0) self.allocator.free(self.styles);
            self.styles = try self.stylesheet.computeAll(self.allocator, &self.tree);
            self.tree.style_dirty = false;
        }
        if (self.tree.layout_dirty) {
            if (self.boxes.len > 0) self.allocator.free(self.boxes);
            self.boxes = try layout.computeLayout(
                self.allocator,
                &self.tree,
                self.styles,
                @intCast(self.framebuffer.width),
                @intCast(self.framebuffer.height),
            );
            self.tree.layout_dirty = false;
        }
        if (self.tree.paint_dirty) {
            try self.display_list.build(self.allocator, &self.tree, self.styles, self.boxes);
            self.framebuffer.executeDisplayList(&self.display_list, self.canvases.items);
            self.tree.paint_dirty = false;
        }
    }

    /// Hit-test a pointer click at `(x, y)` and return the hit `NodeId` and its registered handler id.
    pub fn clickAt(self: *UiEngine, x: i32, y: i32) ?struct { node: dom.NodeId, handler_id: u32 } {
        const hit = layout.hitTest(&self.tree, self.boxes, x, y) orelse return null;
        // Bubble up to nearest ancestor with a click handler.
        var cur = hit;
        while (!cur.isNone()) {
            const n = self.tree.nodeConst(cur);
            if (n.click_handler_id != 0) {
                return .{ .node = cur, .handler_id = n.click_handler_id };
            }
            cur = n.parent;
        }
        return .{ .node = hit, .handler_id = 0 };
    }
};

test {
    _ = dom;
    _ = css;
    _ = font;
    _ = layout;
    _ = paint;
    _ = script;
    _ = rutines;
    _ = virtio_gpu;
    _ = virtio_input;
    _ = input_state;
    _ = svg;
    _ = native_rpc;
    _ = gpu_plugin;
    _ = validator;
}

test "CSS cascade specificity (#id > .class > tag, inline override, :hover)" {
    const gpa = std.testing.allocator;
    var engine = try UiEngine.init(gpa, 320, 200);
    defer engine.deinit();

    try engine.setCss(
        \\button { background-color: #333333; color: #ffffff; }
        \\.primary { background-color: #2266dd; }
        \\#run_btn { background-color: #22aa55; }
        \\#run_btn:hover { background-color: #44dd77; }
    );

    const btn = try engine.tree.createElement("button");
    try engine.tree.setClass(btn, "primary");
    try engine.tree.setId(btn, "run_btn");
    try engine.tree.appendChild(engine.tree.body_id, btn);

    try engine.renderFrame();
    try std.testing.expectEqual(css.Color.rgba(0x22, 0xaa, 0x55, 255), engine.styles[btn.idx()].background);

    // Activate `:hover` pseudo-state -> higher specificity rule wins.
    engine.tree.node(btn).pseudo.hover = true;
    engine.tree.markDirty();
    try engine.renderFrame();
    try std.testing.expectEqual(css.Color.rgba(0x44, 0xdd, 0x77, 255), engine.styles[btn.idx()].background);
}

test "Dynamic React-like UI built in zRun + click hit-test + Canvas 2D waveform + RGBA32 frame" {
    const gpa = std.testing.allocator;
    var engine = try UiEngine.init(gpa, 480, 300);
    defer engine.deinit();

    try engine.setCss(
        \\body { display: flex; flex-direction: column; padding: 12px; gap: 10px; background-color: #10141c; }
        \\.toolbar { display: flex; flex-direction: row; height: 40px; gap: 8px; align-items: center; }
        \\.btn { width: 110px; height: 32px; padding: 8px; background-color: #2563eb; color: #ffffff; border-width: 1px; border-color: #60a5fa; }
        \\#status { flex-grow: 1; height: 32px; padding: 8px; background-color: #1e293b; color: #e2e8f0; }
        \\#scope { width: 456px; height: 220px; border-width: 1px; border-color: #334155; }
    );

    // 1. Mount dynamic Converged instrument panel purely from JS running in zRun!
    try engine.runJs(
        \\var bar = document.createElement("div");
        \\bar.setClass("toolbar");
        \\document.body.appendChild(bar);
        \\
        \\var btn = document.createElement("button");
        \\btn.setAttribute("id", "toggle_btn");
        \\btn.setClass("btn");
        \\btn.setText("RUN");
        \\btn.onClick(1);
        \\bar.appendChild(btn);
        \\
        \\var status = document.createElement("div");
        \\status.setAttribute("id", "status");
        \\status.setText("IDLE 0HZ");
        \\bar.appendChild(status);
        \\
        \\var scope = document.createElement("canvas");
        \\scope.setAttribute("id", "scope");
        \\document.body.appendChild(scope);
        \\scope.initCanvas(456, 220);
        \\scope.clearRect("#0b1120");
        \\scope.drawLine(0, 110, 455, 110, "#1e293b");
    );

    try engine.renderFrame();
    const digest_before = engine.framebuffer.frameDigest();

    // Verify Flex layout geometry: toggle_btn is inside toolbar at (12, 16) with size 110x32.
    const btn_id = engine.tree.getElementById("toggle_btn").?;
    const btn_box = engine.boxes[btn_id.idx()];
    try std.testing.expectEqual(@as(i32, 110), btn_box.w);
    try std.testing.expectEqual(@as(i32, 32), btn_box.h);

    // 2. Simulate pointer click at the center of toggle_btn!
    const click = engine.clickAt(btn_box.x + 10, btn_box.y + 10).?;
    try std.testing.expectEqual(btn_id, click.node);
    try std.testing.expectEqual(@as(u32, 1), click.handler_id);

    // 3. Dispatch click handler in zRun -> updates button, status text, and draws waveform on Canvas 2D!
    try engine.runJs(
        \\var b = document.getElementById("toggle_btn");
        \\b.setText("STOP");
        \\b.setStyle("background-color: #dc2626;");
        \\var s = document.getElementById("status");
        \\s.setText("ACTIVE 1000HZ");
        \\var c = document.getElementById("scope");
        \\c.clearRect("#0b1120");
        \\c.drawLine(10, 110, 120, 30, "#22c55e");
        \\c.drawLine(120, 30, 240, 190, "#22c55e");
        \\c.drawLine(240, 190, 360, 40, "#22c55e");
        \\c.drawLine(360, 40, 445, 110, "#22c55e");
    );

    try engine.renderFrame();
    const digest_after = engine.framebuffer.frameDigest();

    // Framebuffer changed deterministically and button background pixel is now red (#dc2626).
    try std.testing.expect(!std.mem.eql(u8, &digest_before, &digest_after));
    const px = engine.framebuffer.pixels[@as(usize, @intCast(btn_box.y + 2)) * engine.framebuffer.width + @as(usize, @intCast(btn_box.x + 2))];
    try std.testing.expectEqual(css.Color.rgba(0xdc, 0x26, 0x26, 255), px);

    // Verify valid PPM frame encoding.
    const ppm = try engine.framebuffer.encodePpmAlloc(gpa);
    defer gpa.free(ppm);
    try std.testing.expect(std.mem.startsWith(u8, ppm, "P6\n480 300\n255\n"));
}
