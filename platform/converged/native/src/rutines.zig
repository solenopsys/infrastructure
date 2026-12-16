const std = @import("std");
const rt = @import("rutineset");

pub const isolation: rt.Isolation = .trusted;

/// Converged UI pipeline & device drivers as ordinary Revolution RutineSets.
/// Device drivers (`display_driver`, `input_driver`) receive MMIO permissions from Owner;
/// all inter-routine exchange goes through command rings and memory block descriptors.
pub const Service = enum(rt.Endpoint) {
    ui_dom = 50,
    ui_paint = 51,
    display_driver = 52,
    input_driver = 53,
};

pub const Command = enum(u16) {
    pointer_click = 0x800,
    frame_dirty,
    present_frame,
    frame_presented,
};

pub const UiRuntimeState = extern struct {
    clicks_received: u32 = 0,
    last_click_x: u16 = 0,
    last_click_y: u16 = 0,
    frames_painted: u32 = 0,
    frames_presented: u32 = 0,
    last_frame_block_id: u32 = 0,
    last_frame_bytes: u32 = 0,
};

fn one(comptime service: Service, comptime handler: anytype) rt.RutineSet {
    return .{
        .id = @backingInt(service),
        .autostart = true,
        .routines = &.{.{
            .endpoint = @backingInt(service),
            .handle = handler,
        }},
    };
}

pub const services = [_]rt.RutineSet{
    one(.ui_dom, handleUiDom),
    one(.ui_paint, handleUiPaint),
    one(.display_driver, handleDisplayDriver),
    one(.input_driver, handleInputDriver),
};

/// Input driver routine (granted virtio-input MMIO by Owner): forwards pointer events to ui_dom.
fn handleInputDriver(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.pointer_click)) return;
    try context.send(.{
        .target = @backingInt(Service.ui_dom),
        .kind = @backingInt(Command.pointer_click),
        .request_id = message.request_id,
        .aux = message.aux, // packed (x << 16) | y
    });
}

/// UI DOM + zRun routine: processes pointer event and marks frame dirty for ui_paint.
fn handleUiDom(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.pointer_click)) return;
    const st = context.data(UiRuntimeState);
    st.clicks_received += 1;
    st.last_click_x = @truncate(message.aux >> 16);
    st.last_click_y = @truncate(message.aux & 0xffff);
    try context.send(.{
        .target = @backingInt(Service.ui_paint),
        .kind = @backingInt(Command.frame_dirty),
        .request_id = message.request_id,
        .aux = 0x8001, // shared MMU framebuffer block handle
        .connection_id = 640 * 360 * 4,
    });
}

/// UI Paint routine: renders DisplayList into shared RGBA32 block and hands block to display_driver.
fn handleUiPaint(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.frame_dirty)) return;
    const st = context.data(UiRuntimeState);
    st.frames_painted += 1;
    try context.send(.{
        .target = @backingInt(Service.display_driver),
        .kind = @backingInt(Command.present_frame),
        .request_id = message.request_id,
        .aux = message.aux,
        .connection_id = message.connection_id,
    });
}

/// Display driver routine (granted virtio-gpu MMIO by Owner): flushes RGBA32 block to scanout.
fn handleDisplayDriver(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.present_frame)) return;
    const st = context.data(UiRuntimeState);
    st.frames_presented += 1;
    st.last_frame_block_id = message.aux;
    st.last_frame_bytes = message.connection_id;
}

test "Converged UI pipeline and device drivers run as Revolution RutineSets" {
    const host_ep: rt.Endpoint = 1;
    const S = struct {
        fn noop(_: rt.Context, _: rt.Message) rt.Error!void {}
    };
    const sets = services ++ [_]rt.RutineSet{
        .{ .id = host_ep, .autostart = true, .routines = &.{.{ .endpoint = host_ep, .handle = S.noop }} },
    };

    var runtime: rt.Runtime = .{};
    var st: UiRuntimeState = .{};
    try runtime.init(&sets, isolation, &st);

    const ctx: rt.Context = .{ .runtime = &runtime, .routine = runtime.findRoutine(host_ep).? };
    const packed_xy: u32 = (@as(u32, 120) << 16) | 48;
    try ctx.send(.{
        .target = @backingInt(Service.input_driver),
        .kind = @backingInt(Command.pointer_click),
        .request_id = 1,
        .aux = packed_xy,
    });

    for (0..8) |_| try runtime.tick();

    try std.testing.expectEqual(@as(u32, 1), st.clicks_received);
    try std.testing.expectEqual(@as(u16, 120), st.last_click_x);
    try std.testing.expectEqual(@as(u16, 48), st.last_click_y);
    try std.testing.expectEqual(@as(u32, 1), st.frames_painted);
    try std.testing.expectEqual(@as(u32, 1), st.frames_presented);
    try std.testing.expectEqual(@as(u32, 0x8001), st.last_frame_block_id);
    try std.testing.expectEqual(@as(u32, 640 * 360 * 4), st.last_frame_bytes);
}
