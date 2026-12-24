const std = @import("std");
const zrun = @import("zrun");
const dom = @import("../render/dom.zig");
const css = @import("../render/css.zig");
const paint = @import("../render/paint.zig");

/// Compact JS prelude injected before Surface scripts running in `zRun`.
/// Exposes React-friendly DOM & Canvas 2D helpers backed by the Zig `__host` bridge.
pub const js_prelude =
    \\function __ui(req) {
    \\  req.op = "plugin.call";
    \\  return JSON.parse(__host(JSON.stringify(req)));
    \\}
    \\function __wrap(id) {
    \\  return {
    \\    id: id,
    \\    appendChild: function(child) { __ui({ m: "append", p: id, c: child.id }); return child; },
    \\    removeChild: function(child) { __ui({ m: "remove", p: id, c: child.id }); return child; },
    \\    setAttribute: function(k, v) { __ui({ m: "attr", n: id, k: k, v: v }); },
    \\    setText: function(t) { __ui({ m: "text", n: id, v: t }); },
    \\    setStyle: function(s) { __ui({ m: "style", n: id, v: s }); },
    \\    setClass: function(c) { __ui({ m: "class", n: id, v: c }); },
    \\    onClick: function(hid) { __ui({ m: "onclick", n: id, h: hid }); },
    \\    initCanvas: function(w, h) { return __ui({ m: "canvas_init", n: id, w: w, h: h }).cid; },
    \\    clearRect: function(col) { __ui({ m: "canvas_clear", n: id, col: col }); },
    \\    fillRect: function(x, y, w, h, col) { __ui({ m: "canvas_rect", n: id, x: x, y: y, w: w, h: h, col: col }); },
    \\    drawLine: function(x0, y0, x1, y1, col) { __ui({ m: "canvas_line", n: id, x0: x0, y0: y0, x1: x1, y1: y1, col: col }); }
    \\  };
    \\}
    \\var document = {
    \\  body: __wrap(1),
    \\  createElement: function(tag) { return __wrap(__ui({ m: "create", tag: tag }).id); },
    \\  getElementById: function(idStr) {
    \\    var r = __ui({ m: "by_id", id: idStr });
    \\    return r.found ? __wrap(r.id) : null;
    \\  }
    \\};
    \\
;

pub const ScriptHost = struct {
    allocator: std.mem.Allocator,
    tree: *dom.DomTree,
    canvases: *std.ArrayList(paint.Surface),

    pub fn runScript(self: *ScriptHost, js_source: []const u8) !void {
        var vm_arena = std.heap.ArenaAllocator.init(self.allocator);
        defer vm_arena.deinit();
        const arena_alloc = vm_arena.allocator();

        const full_src = try std.mem.concat(arena_alloc, u8, &.{ js_prelude, js_source, "\nundefined;\n" });

        var program = try zrun.compiler.compile(arena_alloc, full_src);
        defer program.deinit(arena_alloc);

        var out_buf: [4096]u8 = undefined;
        var err_buf: [4096]u8 = undefined;
        var out_w = std.Io.Writer.fixed(&out_buf);
        var err_w = std.Io.Writer.fixed(&err_buf);

        const had_error = try zrun.execution.executeWithOptions(
            arena_alloc,
            program.bytecode(),
            &out_w,
            &err_w,
            .{
                .plugin_context = self,
                .plugin_call = dispatchPluginCall,
            },
        );
        if (had_error) {
            std.debug.print("zRun script error: {s}\n", .{err_w.buffered()});
            return error.ScriptExecutionFailed;
        }
    }

    fn dispatchPluginCall(raw_ctx: ?*anyopaque, allocator: std.mem.Allocator, request_json: []const u8) anyerror![]const u8 {
        const self: *ScriptHost = @ptrCast(@alignCast(raw_ctx.?));
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, request_json, .{});
        defer parsed.deinit();

        const obj = parsed.value.object;
        const m = obj.get("m").?.string;

        if (std.mem.eql(u8, m, "create")) {
            const tag = obj.get("tag").?.string;
            const id = try self.tree.createElement(tag);
            return std.fmt.allocPrint(allocator, "{{\"id\":{d}}}", .{id.idx()});
        } else if (std.mem.eql(u8, m, "append")) {
            const p: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("p").?.integer)));
            const c: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("c").?.integer)));
            try self.tree.appendChild(p, c);
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "remove")) {
            const p: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("p").?.integer)));
            const c: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("c").?.integer)));
            self.tree.removeChild(p, c);
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "attr")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const k = obj.get("k").?.string;
            const v = obj.get("v").?.string;
            try self.tree.setAttribute(n, k, v);
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "text")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const v = obj.get("v").?.string;
            try self.tree.setText(n, v);
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "style")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const v = obj.get("v").?.string;
            try self.tree.setInlineStyle(n, v);
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "class")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const v = obj.get("v").?.string;
            try self.tree.setClass(n, v);
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "onclick")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const h: u32 = @intCast(obj.get("h").?.integer);
            self.tree.node(n).click_handler_id = h;
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "by_id")) {
            const id_str = obj.get("id").?.string;
            if (self.tree.getElementById(id_str)) |found| {
                return std.fmt.allocPrint(allocator, "{{\"found\":true,\"id\":{d}}}", .{found.idx()});
            }
            return try allocator.dupe(u8, "{\"found\":false}");
        } else if (std.mem.eql(u8, m, "canvas_init")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const w: u32 = @intCast(obj.get("w").?.integer);
            const h: u32 = @intCast(obj.get("h").?.integer);
            const cid: u32 = @intCast(self.canvases.items.len);
            try self.canvases.append(self.allocator, try paint.Surface.init(self.allocator, w, h));
            self.tree.node(n).canvas_id = cid;
            self.tree.markDirty();
            return std.fmt.allocPrint(allocator, "{{\"cid\":{d}}}", .{cid});
        } else if (std.mem.eql(u8, m, "canvas_clear")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const col = css.parseColor(obj.get("col").?.string);
            if (self.tree.node(n).canvas_id) |cid| {
                self.canvases.items[cid].clear(col);
                self.tree.paint_dirty = true;
            }
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "canvas_rect")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const x: i32 = @intCast(obj.get("x").?.integer);
            const y: i32 = @intCast(obj.get("y").?.integer);
            const w: i32 = @intCast(obj.get("w").?.integer);
            const h: i32 = @intCast(obj.get("h").?.integer);
            const col = css.parseColor(obj.get("col").?.string);
            if (self.tree.node(n).canvas_id) |cid| {
                self.canvases.items[cid].fillRect(x, y, w, h, col);
                self.tree.paint_dirty = true;
            }
            return try allocator.dupe(u8, "{\"ok\":true}");
        } else if (std.mem.eql(u8, m, "canvas_line")) {
            const n: dom.NodeId = @enumFromInt(@as(u32, @intCast(obj.get("n").?.integer)));
            const x0: i32 = @intCast(obj.get("x0").?.integer);
            const y0: i32 = @intCast(obj.get("y0").?.integer);
            const x1: i32 = @intCast(obj.get("x1").?.integer);
            const y1: i32 = @intCast(obj.get("y1").?.integer);
            const col = css.parseColor(obj.get("col").?.string);
            if (self.tree.node(n).canvas_id) |cid| {
                self.canvases.items[cid].drawLine(x0, y0, x1, y1, col);
                self.tree.paint_dirty = true;
            }
            return try allocator.dupe(u8, "{\"ok\":true}");
        }
        return error.UnknownUiBridgeMethod;
    }
};

test "script: zRun host bridge mutates DOM and Canvas 2D surface" {
    const gpa = std.testing.allocator;
    var tree = try dom.DomTree.init(gpa);
    defer tree.deinit();
    var canvases: std.ArrayList(paint.Surface) = .empty;
    defer {
        for (canvases.items) |*c| c.deinit();
        canvases.deinit(gpa);
    }

    var host = ScriptHost{
        .allocator = gpa,
        .tree = &tree,
        .canvases = &canvases,
    };

    try host.runScript(
        \\var el = document.createElement("button");
        \\el.setAttribute("id", "b1");
        \\el.setText("GO");
        \\el.onClick(7);
        \\document.body.appendChild(el);
        \\var c = document.createElement("canvas");
        \\c.initCanvas(16, 16);
        \\c.fillRect(0, 0, 4, 4, "#ff0000");
        \\document.body.appendChild(c);
    );

    const b1 = tree.getElementById("b1").?;
    try std.testing.expectEqualStrings("GO", tree.nodeConst(b1).text);
    try std.testing.expectEqual(@as(u32, 7), tree.nodeConst(b1).click_handler_id);
    try std.testing.expectEqual(@as(usize, 1), canvases.items.len);
    try std.testing.expectEqual(css.Color.rgba(255, 0, 0, 255), canvases.items[0].pixels[0]);
}
