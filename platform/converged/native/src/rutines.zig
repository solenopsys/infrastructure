const std = @import("std");
const rt = @import("rutineset");

pub const isolation: rt.Isolation = .trusted;

/// Distinct Revolution RutineSet IDs enforcing strict separation between
/// the Converged browser RutineSet and hardware device driver RutineSets.
pub const SetId = enum(rt.SetId) {
    browser = 50,
    display_driver = 60,
    input_driver = 61,
};

pub const Endpoint = enum(rt.Endpoint) {
    // Inside `SetId.browser` (no hardware MMIO permissions):
    ui_dom = 50,
    ui_paint = 51,
    zrun_script = 52,
    // Separate hardware-privileged RutineSets (MMIO granted by Owner):
    display_driver = 60,
    input_driver = 61,
};

pub const Command = enum(u16) {
    pointer_click = 0x800,
    dispatch_event,
    ui_mutation_batch, // ZUI1 binary DOM/Canvas mutation block from zRun -> ui_dom
    frame_dirty,
    present_frame,
};

pub const UiRuntimeState = extern struct {
    clicks_received: u32 = 0,
    last_click_x: u16 = 0,
    last_click_y: u16 = 0,
    js_events_handled: u32 = 0,
    mutation_batches_applied: u32 = 0,
    frames_painted: u32 = 0,
    frames_presented: u32 = 0,
    last_frame_block_id: u32 = 0,
    last_frame_bytes: u32 = 0,
};

/// Browser RutineSet: `ui_dom` + `ui_paint` + `zrun_script` (no hardware access).
pub const browser_set: rt.RutineSet = .{
    .id = @backingInt(SetId.browser),
    .autostart = true,
    .routines = &.{
        .{ .endpoint = @backingInt(Endpoint.ui_dom), .handle = handleUiDom },
        .{ .endpoint = @backingInt(Endpoint.ui_paint), .handle = handleUiPaint },
        .{ .endpoint = @backingInt(Endpoint.zrun_script), .handle = handleZrunScript },
    },
};

/// Separate Display Driver RutineSet (Owner grants VirtIO-GPU / SoC GPU MMIO).
pub const display_driver_set: rt.RutineSet = .{
    .id = @backingInt(SetId.display_driver),
    .autostart = true,
    .routines = &.{
        .{ .endpoint = @backingInt(Endpoint.display_driver), .handle = handleDisplayDriver },
    },
};

/// Separate Input Driver RutineSet (Owner grants VirtIO-Input / HID MMIO).
pub const input_driver_set: rt.RutineSet = .{
    .id = @backingInt(SetId.input_driver),
    .autostart = true,
    .routines = &.{
        .{ .endpoint = @backingInt(Endpoint.input_driver), .handle = handleInputDriver },
    },
};

pub const all_sets = [_]rt.RutineSet{
    browser_set,
    display_driver_set,
    input_driver_set,
};

/// Input driver routine (separate RutineSet 61): forwards normalized pointer events to browser `ui_dom`.
fn handleInputDriver(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.pointer_click)) return;
    try context.send(.{
        .target = @backingInt(Endpoint.ui_dom),
        .kind = @backingInt(Command.pointer_click),
        .request_id = message.request_id,
        .aux = message.aux, // packed (x << 16) | y
    });
}

/// Browser `ui_dom` routine (RutineSet 50):
/// 1) On `pointer_click`: hit-tests and forwards event to `zrun_script` routine.
/// 2) On `ui_mutation_batch` from `zrun_script`: applies DOM patch and triggers `ui_paint`.
fn handleUiDom(context: rt.Context, message: rt.Message) rt.Error!void {
    const st = context.data(UiRuntimeState);
    switch (message.kind) {
        @backingInt(Command.pointer_click) => {
            st.clicks_received += 1;
            st.last_click_x = @truncate(message.aux >> 16);
            st.last_click_y = @truncate(message.aux & 0xffff);
            try context.send(.{
                .target = @backingInt(Endpoint.zrun_script),
                .kind = @backingInt(Command.dispatch_event),
                .request_id = message.request_id,
                .aux = message.aux,
            });
        },
        @backingInt(Command.ui_mutation_batch) => {
            st.mutation_batches_applied += 1;
            try context.send(.{
                .target = @backingInt(Endpoint.ui_paint),
                .kind = @backingInt(Command.frame_dirty),
                .request_id = message.request_id,
                .aux = 0x8001, // shared MMU RGBA32 framebuffer block handle
                .connection_id = 640 * 360 * 4,
            });
        },
        else => {},
    }
}

/// Browser `zrun_script` routine (RutineSet 50): runs JS callback and emits a batched DOM mutation block.
fn handleZrunScript(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.dispatch_event)) return;
    const st = context.data(UiRuntimeState);
    st.js_events_handled += 1;
    try context.send(.{
        .target = @backingInt(Endpoint.ui_dom),
        .kind = @backingInt(Command.ui_mutation_batch),
        .request_id = message.request_id,
        .aux = 0x8002, // ZUI1 mutation batch block handle
    });
}

/// Browser `ui_paint` routine (RutineSet 50): rasterizes DisplayList and sends RGBA32 block to `display_driver` (RutineSet 60).
fn handleUiPaint(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.frame_dirty)) return;
    const st = context.data(UiRuntimeState);
    st.frames_painted += 1;
    try context.send(.{
        .target = @backingInt(Endpoint.display_driver),
        .kind = @backingInt(Command.present_frame),
        .request_id = message.request_id,
        .aux = message.aux,
        .connection_id = message.connection_id,
    });
}

/// Display driver routine (separate RutineSet 60): flushes RGBA32 block to hardware scanout.
fn handleDisplayDriver(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.present_frame)) return;
    const st = context.data(UiRuntimeState);
    st.frames_presented += 1;
    st.last_frame_block_id = message.aux;
    st.last_frame_bytes = message.connection_id;
}

test "Converged browser RutineSet (50) exchanges IPC with separate input (61) and display (60) driver RutineSets" {
    const host_ep: rt.Endpoint = 1;
    const S = struct {
        fn noop(_: rt.Context, _: rt.Message) rt.Error!void {}
    };
    const sets = all_sets ++ [_]rt.RutineSet{
        .{ .id = host_ep, .autostart = true, .routines = &.{.{ .endpoint = host_ep, .handle = S.noop }} },
    };

    var runtime: rt.Runtime = .{};
    var st: UiRuntimeState = .{};
    try runtime.init(&sets, isolation, &st);

    const ctx: rt.Context = .{ .runtime = &runtime, .routine = runtime.findRoutine(host_ep).? };
    const packed_xy: u32 = (@as(u32, 120) << 16) | 48;
    try ctx.send(.{
        .target = @backingInt(Endpoint.input_driver),
        .kind = @backingInt(Command.pointer_click),
        .request_id = 1,
        .aux = packed_xy,
    });

    for (0..10) |_| try runtime.tick();

    try std.testing.expectEqual(@as(u32, 1), st.clicks_received);
    try std.testing.expectEqual(@as(u16, 120), st.last_click_x);
    try std.testing.expectEqual(@as(u16, 48), st.last_click_y);
    try std.testing.expectEqual(@as(u32, 1), st.js_events_handled);
    try std.testing.expectEqual(@as(u32, 1), st.mutation_batches_applied);
    try std.testing.expectEqual(@as(u32, 1), st.frames_painted);
    try std.testing.expectEqual(@as(u32, 1), st.frames_presented);
    try std.testing.expectEqual(@as(u32, 0x8001), st.last_frame_block_id);
    try std.testing.expectEqual(@as(u32, 640 * 360 * 4), st.last_frame_bytes);
}
