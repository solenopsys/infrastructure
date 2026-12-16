const std = @import("std");
const native = @import("root.zig");

const BridgeState = struct {
    engine: native.UiEngine,
    running: bool = false,
    clicks: u32 = 0,
};

export fn converged_init(width: u32, height: u32) callconv(.c) ?*anyopaque {
    const alloc = std.heap.page_allocator;
    const st = alloc.create(BridgeState) catch return null;
    st.* = .{
        .engine = native.UiEngine.init(alloc, width, height) catch {
            alloc.destroy(st);
            return null;
        },
    };

    st.engine.setCss(
        \\body { display: flex; flex-direction: column; padding: 16px; gap: 12px; background-color: #0f172a; }
        \\.header { height: 42px; padding: 10px; background-color: #1e293b; color: #f8fafc; font-size: 24px; }
        \\.toolbar { display: flex; flex-direction: row; height: 48px; gap: 12px; align-items: center; }
        \\.btn-run { width: 130px; height: 42px; padding: 12px; background-color: #2563eb; color: #ffffff; border-width: 2px; border-color: #60a5fa; }
        \\.btn-stop { width: 130px; height: 42px; padding: 12px; background-color: #dc2626; color: #ffffff; border-width: 2px; border-color: #f87171; }
        \\#status { flex-grow: 1; height: 42px; padding: 12px; background-color: #1e293b; color: #e2e8f0; border-width: 1px; border-color: #334155; }
        \\#scope { width: 608px; height: 210px; border-width: 1px; border-color: #334155; }
    ) catch return null;

    // Mount the 2-button UI purely from JS inside zRun.
    st.engine.runJs(
        \\var hdr = document.createElement("div");
        \\hdr.setClass("header");
        \\hdr.setText("CONVERGED NATIVE UI  ZRUN");
        \\document.body.appendChild(hdr);
        \\
        \\var bar = document.createElement("div");
        \\bar.setClass("toolbar");
        \\document.body.appendChild(bar);
        \\
        \\var bRun = document.createElement("button");
        \\bRun.setAttribute("id", "btn_run");
        \\bRun.setClass("btn-run");
        \\bRun.setText("RUN");
        \\bRun.onClick(1);
        \\bar.appendChild(bRun);
        \\
        \\var bStop = document.createElement("button");
        \\bStop.setAttribute("id", "btn_stop");
        \\bStop.setClass("btn-stop");
        \\bStop.setText("STOP");
        \\bStop.onClick(2);
        \\bar.appendChild(bStop);
        \\
        \\var status = document.createElement("div");
        \\status.setAttribute("id", "status");
        \\status.setText("STATE: READY");
        \\bar.appendChild(status);
        \\
        \\var scope = document.createElement("canvas");
        \\scope.setAttribute("id", "scope");
        \\document.body.appendChild(scope);
        \\scope.initCanvas(608, 210);
        \\scope.clearRect("#020617");
        \\scope.drawLine(0, 105, 607, 105, "#1e293b");
    ) catch return null;

    st.engine.renderFrame() catch return null;
    return st;
}

export fn converged_click(raw: ?*anyopaque, x: i32, y: i32) callconv(.c) u32 {
    const st: *BridgeState = @ptrCast(@alignCast(raw orelse return 0));
    const hit = st.engine.clickAt(x, y) orelse return 0;
    if (hit.handler_id == 0) return 0;

    st.clicks += 1;
    if (hit.handler_id == 1) {
        st.running = true;
        st.engine.runJs(
            \\var r = document.getElementById("btn_run");
            \\r.setStyle("background-color: #16a34a; border-color: #4ade80;");
            \\var s = document.getElementById("btn_stop");
            \\s.setStyle("background-color: #475569; border-color: #64748b;");
            \\var st = document.getElementById("status");
            \\st.setText("STATE: RUNNING  1000HZ");
            \\var c = document.getElementById("scope");
            \\c.clearRect("#020617");
            \\c.drawLine(0, 105, 607, 105, "#1e293b");
            \\c.drawLine(10, 105, 90, 30, "#22c55e");
            \\c.drawLine(90, 30, 190, 180, "#22c55e");
            \\c.drawLine(190, 180, 290, 30, "#22c55e");
            \\c.drawLine(290, 30, 390, 180, "#22c55e");
            \\c.drawLine(390, 180, 490, 30, "#22c55e");
            \\c.drawLine(490, 30, 595, 105, "#22c55e");
        ) catch return 0;
    } else if (hit.handler_id == 2) {
        st.running = false;
        st.engine.runJs(
            \\var r = document.getElementById("btn_run");
            \\r.setStyle("background-color: #2563eb; border-color: #60a5fa;");
            \\var s = document.getElementById("btn_stop");
            \\s.setStyle("background-color: #dc2626; border-color: #f87171;");
            \\var st = document.getElementById("status");
            \\st.setText("STATE: STOPPED");
            \\var c = document.getElementById("scope");
            \\c.clearRect("#020617");
            \\c.drawLine(0, 105, 607, 105, "#ef4444");
        ) catch return 0;
    }

    st.engine.renderFrame() catch return 0;
    return hit.handler_id;
}

export fn converged_pixels(raw: ?*anyopaque) callconv(.c) ?[*]const u8 {
    const st: *BridgeState = @ptrCast(@alignCast(raw orelse return null));
    return @ptrCast(st.engine.framebuffer.pixels.ptr);
}

export fn converged_deinit(raw: ?*anyopaque) callconv(.c) void {
    const st: *BridgeState = @ptrCast(@alignCast(raw orelse return));
    st.engine.deinit();
    std.heap.page_allocator.destroy(st);
}

test "c_window_bridge: init, click RUN and STOP, and read RGBA32 pixels" {
    const h = converged_init(640, 360).?;
    defer converged_deinit(h);
    try std.testing.expect(converged_pixels(h) != null);
    // Click RUN button (around x=40, y=80)
    try std.testing.expectEqual(@as(u32, 1), converged_click(h, 40, 80));
    // Click STOP button (around x=180, y=80)
    try std.testing.expectEqual(@as(u32, 2), converged_click(h, 180, 80));
}
