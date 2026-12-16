const std = @import("std");
const rt = @import("rutineset");

/// VirtIO-GPU 1.2 device ID on VirtIO-MMIO transport.
pub const virtio_device_id: u32 = 16;

/// VirtIO-GPU 2D control command types (VirtIO 1.2 §5.7.6.7).
pub const CmdType = enum(u32) {
    get_display_info = 0x0100,
    resource_create_2d = 0x0101,
    resource_unref = 0x0102,
    set_scanout = 0x0103,
    resource_flush = 0x0104,
    transfer_to_host_2d = 0x0105,
    resource_attach_backing = 0x0106,
    ok_nodata = 0x1100,
    ok_display_info = 0x1101,
};

pub const PixelFormat = enum(u32) {
    b8g8r8a8_unorm = 1,
    r8g8b8a8_unorm = 67,
};

pub const CtrlHeader = extern struct {
    kind: u32,
    flags: u32 = 0,
    fence_id: u64 = 0,
    ctx_id: u32 = 0,
    ring_idx: u8 = 0,
    padding: [3]u8 = .{ 0, 0, 0 },
};

pub const Rect = extern struct {
    x: u32 = 0,
    y: u32 = 0,
    width: u32,
    height: u32,
};

pub const ResourceCreate2d = extern struct {
    hdr: CtrlHeader = .{ .kind = @intFromEnum(CmdType.resource_create_2d) },
    resource_id: u32,
    format: u32 = @intFromEnum(PixelFormat.r8g8b8a8_unorm),
    width: u32,
    height: u32,
};

pub const MemEntry = extern struct {
    addr: u64,
    length: u32,
    padding: u32 = 0,
};

pub const ResourceAttachBacking = extern struct {
    hdr: CtrlHeader = .{ .kind = @intFromEnum(CmdType.resource_attach_backing) },
    resource_id: u32,
    nr_entries: u32 = 1,
    entry: MemEntry,
};

pub const SetScanout = extern struct {
    hdr: CtrlHeader = .{ .kind = @intFromEnum(CmdType.set_scanout) },
    rect: Rect,
    scanout_id: u32 = 0,
    resource_id: u32,
};

pub const TransferToHost2d = extern struct {
    hdr: CtrlHeader = .{ .kind = @intFromEnum(CmdType.transfer_to_host_2d) },
    rect: Rect,
    offset: u64 = 0,
    resource_id: u32,
    padding: u32 = 0,
};

pub const ResourceFlush = extern struct {
    hdr: CtrlHeader = .{ .kind = @intFromEnum(CmdType.resource_flush) },
    rect: Rect,
    resource_id: u32,
    padding: u32 = 0,
};

comptime {
    if (@sizeOf(CtrlHeader) != 24) @compileError("VirtIO-GPU CtrlHeader must be 24 bytes");
    if (@sizeOf(ResourceCreate2d) != 40) @compileError("ResourceCreate2d layout mismatch");
    if (@sizeOf(SetScanout) != 48) @compileError("SetScanout layout mismatch");
    if (@sizeOf(TransferToHost2d) != 56) @compileError("TransferToHost2d layout mismatch");
    if (@sizeOf(ResourceFlush) != 48) @compileError("ResourceFlush layout mismatch");
}

/// VirtIO-GPU 2D scanout controller state owned by the `display_driver` Revolution routine.
pub const ScanoutController = struct {
    mmio_base: usize = 0,
    width: u32 = 0,
    height: u32 = 0,
    resource_id: u32 = 1,
    initialized: bool = false,
    flushes_submitted: u64 = 0,
    last_backing_addr: u64 = 0,
    last_backing_len: u32 = 0,

    pub fn buildInitSequence(
        self: *ScanoutController,
        width: u32,
        height: u32,
        backing_phys_addr: u64,
        backing_len: u32,
    ) struct {
        create: ResourceCreate2d,
        attach: ResourceAttachBacking,
        scanout: SetScanout,
    } {
        self.width = width;
        self.height = height;
        self.last_backing_addr = backing_phys_addr;
        self.last_backing_len = backing_len;
        self.initialized = true;
        return .{
            .create = .{
                .resource_id = self.resource_id,
                .width = width,
                .height = height,
            },
            .attach = .{
                .resource_id = self.resource_id,
                .entry = .{ .addr = backing_phys_addr, .length = backing_len },
            },
            .scanout = .{
                .rect = .{ .width = width, .height = height },
                .resource_id = self.resource_id,
            },
        };
    }

    pub fn buildPresentSequence(self: *ScanoutController) struct {
        transfer: TransferToHost2d,
        flush: ResourceFlush,
    } {
        self.flushes_submitted += 1;
        const r = Rect{ .width = self.width, .height = self.height };
        return .{
            .transfer = .{ .rect = r, .resource_id = self.resource_id },
            .flush = .{ .rect = r, .resource_id = self.resource_id },
        };
    }
};

pub const display_endpoint: rt.Endpoint = 52;
pub const cmd_present_block: u16 = 0x802;

pub fn handleDisplayRoutine(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != cmd_present_block) return;
    const ctrl = context.data(ScanoutController);
    if (!ctrl.initialized) {
        _ = ctrl.buildInitSequence(640, 360, message.aux, message.connection_id);
    }
    _ = ctrl.buildPresentSequence();
}

test "virtio_gpu: 2D scanout command wire layout and Revolution routine flush" {
    var ctrl = ScanoutController{ .mmio_base = 0x0a00_0000 };
    const init_seq = ctrl.buildInitSequence(640, 360, 0x4800_0000, 640 * 360 * 4);
    try std.testing.expectEqual(@intFromEnum(CmdType.resource_create_2d), init_seq.create.hdr.kind);
    try std.testing.expectEqual(@as(u32, 640), init_seq.create.width);
    try std.testing.expectEqual(@as(u64, 0x4800_0000), init_seq.attach.entry.addr);
    try std.testing.expectEqual(@as(u32, 1), init_seq.scanout.resource_id);

    const present = ctrl.buildPresentSequence();
    try std.testing.expectEqual(@intFromEnum(CmdType.transfer_to_host_2d), present.transfer.hdr.kind);
    try std.testing.expectEqual(@intFromEnum(CmdType.resource_flush), present.flush.hdr.kind);
    try std.testing.expectEqual(@as(u64, 1), ctrl.flushes_submitted);
}
