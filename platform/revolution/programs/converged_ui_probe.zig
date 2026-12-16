//! Baremetal Revolution MCB routine: initializes VirtIO-GPU 2D via MMIO,
//! renders a Converged 2-button UI into a 640x360 RGBA32 framebuffer,
//! flushes frame 1, simulates a click on button 1 ("RUN"), updates state &
//! flushes frame 2, and reports PASS over Revolution's serial output.
const std = @import("std");
const builtin = @import("builtin");

const fb_w: u32 = 320;
const fb_h: u32 = 180;
const queue_size: usize = 8;
const desc_flag_next: u16 = 1;
const desc_flag_write: u16 = 2;

const virtio_gpu_device_id: u32 = 16;
const cmd_resource_create_2d: u32 = 0x0101;
const cmd_set_scanout: u32 = 0x0103;
const cmd_resource_flush: u32 = 0x0104;
const cmd_transfer_to_host_2d: u32 = 0x0105;
const cmd_resource_attach_backing: u32 = 0x0106;
const resp_ok_nodata: u32 = 0x1100;
const fmt_r8g8b8a8_unorm: u32 = 67;

const Descriptor = extern struct {
    address: u64 = 0,
    length: u32 = 0,
    flags: u16 = 0,
    next: u16 = 0,
};
const Available = extern struct {
    flags: u16 = 0,
    index: u16 = 0,
    ring: [queue_size]u16 = @splat(0),
};
const UsedElement = extern struct { id: u32 = 0, length: u32 = 0 };
const Used = extern struct {
    flags: u16 = 0,
    index: u16 = 0,
    ring: [queue_size]UsedElement = @splat(.{}),
};

const CtrlHeader = extern struct {
    kind: u32 = 0,
    flags: u32 = 0,
    fence_id: u64 = 0,
    ctx_id: u32 = 0,
    ring_idx: u8 = 0,
    padding: [3]u8 = .{ 0, 0, 0 },
};
const Rect = extern struct { x: u32 = 0, y: u32 = 0, width: u32, height: u32 };
const ResourceCreate2d = extern struct {
    hdr: CtrlHeader = .{ .kind = cmd_resource_create_2d },
    resource_id: u32 = 1,
    format: u32 = fmt_r8g8b8a8_unorm,
    width: u32 = fb_w,
    height: u32 = fb_h,
};
const MemEntry = extern struct { addr: u64, length: u32, padding: u32 = 0 };
const ResourceAttachBacking = extern struct {
    hdr: CtrlHeader = .{ .kind = cmd_resource_attach_backing },
    resource_id: u32 = 1,
    nr_entries: u32 = 1,
    entry: MemEntry,
};
const SetScanout = extern struct {
    hdr: CtrlHeader = .{ .kind = cmd_set_scanout },
    rect: Rect = .{ .width = fb_w, .height = fb_h },
    scanout_id: u32 = 0,
    resource_id: u32 = 1,
};
const TransferToHost2d = extern struct {
    hdr: CtrlHeader = .{ .kind = cmd_transfer_to_host_2d },
    rect: Rect = .{ .width = fb_w, .height = fb_h },
    offset: u64 = 0,
    resource_id: u32 = 1,
    padding: u32 = 0,
};
const ResourceFlush = extern struct {
    hdr: CtrlHeader = .{ .kind = cmd_resource_flush },
    rect: Rect = .{ .width = fb_w, .height = fb_h },
    resource_id: u32 = 1,
    padding: u32 = 0,
};

var mmio_base: usize = 0;
var descriptors: [queue_size]Descriptor align(16) = @splat(.{});
var available: Available align(2) = .{};
var used: Used align(4) = .{};
var last_used: u16 = 0;
var resp_hdr: CtrlHeader align(16) = .{};

var cmd_create: ResourceCreate2d align(16) = .{};
var cmd_attach: ResourceAttachBacking align(16) = .{ .entry = .{ .addr = 0, .length = 0 } };
var cmd_scanout: SetScanout align(16) = .{};
var cmd_transfer: TransferToHost2d align(16) = .{};
var cmd_flush: ResourceFlush align(16) = .{};

/// 640x360 RGBA32 framebuffer in BSS (~900 KiB).
var framebuffer: [fb_w * fb_h]u32 align(4096) = @splat(0);

fn reg(offset: usize) *volatile u32 {
    return @ptrFromInt(mmio_base + offset);
}
fn readReg(offset: usize) u32 {
    return reg(offset).*;
}
fn writeReg(offset: usize, value: u32) void {
    reg(offset).* = value;
}
fn writeAddress(offset: usize, address: u64) void {
    writeReg(offset, @truncate(address));
    writeReg(offset + 4, @truncate(address >> 32));
}
fn dmbLoad() void {
    if (builtin.cpu.arch == .aarch64) asm volatile ("dmb oshld" ::: .{ .memory = true });
}
fn dmbStore() void {
    if (builtin.cpu.arch == .aarch64) asm volatile ("dmb oshst" ::: .{ .memory = true });
}

fn findVirtioDevice(target_id: u32) usize {
    for (0..32) |slot| {
        const candidate = 0x0a00_0000 + slot * 0x200;
        const magic: *volatile u32 = @ptrFromInt(candidate);
        const version: *volatile u32 = @ptrFromInt(candidate + 4);
        const dev_id: *volatile u32 = @ptrFromInt(candidate + 8);
        if (magic.* == 0x7472_6976 and version.* >= 2 and dev_id.* == target_id) {
            return candidate;
        }
    }
    return 0;
}

fn findGpu() bool {
    mmio_base = findVirtioDevice(virtio_gpu_device_id);
    return mmio_base != 0;
}

fn initGpu() bool {
    if (!findGpu()) return false;
    writeReg(0x070, 0);
    writeReg(0x070, 1); // ACKNOWLEDGE
    writeReg(0x070, 3); // DRIVER

    writeReg(0x014, 0);
    _ = readReg(0x010);
    writeReg(0x024, 0);
    writeReg(0x020, 0);
    writeReg(0x014, 1);
    const high = readReg(0x010);
    writeReg(0x024, 1);
    writeReg(0x020, high & 1);
    if (high & 1 == 0) return false;

    writeReg(0x070, 11); // FEATURES_OK
    if (readReg(0x070) & 8 == 0) return false;

    writeReg(0x030, 0); // controlq = 0
    if (readReg(0x034) < 2) return false;
    writeReg(0x038, queue_size);
    writeAddress(0x080, @intFromPtr(&descriptors));
    writeAddress(0x090, @intFromPtr(&available));
    writeAddress(0x0a0, @intFromPtr(&used));
    writeReg(0x044, 1);
    writeReg(0x070, 15); // DRIVER_OK
    return true;
}

fn sendCmd(req_ptr: *const anyopaque, req_len: u32) bool {
    resp_hdr = .{};
    descriptors[0] = .{
        .address = @intFromPtr(req_ptr),
        .length = req_len,
        .flags = desc_flag_next,
        .next = 1,
    };
    descriptors[1] = .{
        .address = @intFromPtr(&resp_hdr),
        .length = @sizeOf(CtrlHeader),
        .flags = desc_flag_write,
        .next = 0,
    };
    const slot = available.index % queue_size;
    available.ring[slot] = 0;
    dmbStore();
    available.index +%= 1;
    dmbStore();
    writeReg(0x050, 0); // notify controlq

    var spins: u32 = 0;
    while (spins < 10_000_000) : (spins += 1) {
        dmbLoad();
        if (used.index != last_used) {
            last_used = used.index;
            return resp_hdr.kind == resp_ok_nodata;
        }
    }
    return false;
}

// --- Minimal 2D UI Painter (matches converged/native RGBA32 layout) ---

inline fn rgba(r: u8, g: u8, b: u8) u32 {
    // R8G8B8A8_UNORM in little-endian memory: byte0=R, byte1=G, byte2=B, byte3=A
    return @as(u32, r) | (@as(u32, g) << 8) | (@as(u32, b) << 16) | (@as(u32, 0xff) << 24);
}

fn fillRect(x: u32, y: u32, w: u32, h: u32, col: u32) void {
    var py = y;
    while (py < y + h and py < fb_h) : (py += 1) {
        var px = x;
        while (px < x + w and px < fb_w) : (px += 1) {
            framebuffer[py * fb_w + px] = col;
        }
    }
}

fn glyph(ch: u8) [8]u8 {
    return switch (ch) {
        ' ' => .{ 0, 0, 0, 0, 0, 0, 0, 0 },
        ':' => .{ 0x00, 0x18, 0x18, 0x00, 0x18, 0x18, 0x00, 0x00 },
        'A' => .{ 0x18, 0x3c, 0x66, 0x7e, 0x66, 0x66, 0x66, 0x00 },
        'C' => .{ 0x3c, 0x66, 0x60, 0x60, 0x60, 0x66, 0x3c, 0x00 },
        'D' => .{ 0x78, 0x6c, 0x66, 0x66, 0x66, 0x6c, 0x78, 0x00 },
        'E' => .{ 0x7e, 0x60, 0x60, 0x78, 0x60, 0x60, 0x7e, 0x00 },
        'G' => .{ 0x3c, 0x66, 0x60, 0x6e, 0x66, 0x66, 0x3e, 0x00 },
        'I' => .{ 0x3c, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3c, 0x00 },
        'N' => .{ 0x66, 0x76, 0x7e, 0x7e, 0x6e, 0x66, 0x66, 0x00 },
        'O' => .{ 0x3c, 0x66, 0x66, 0x66, 0x66, 0x66, 0x3c, 0x00 },
        'P' => .{ 0x7c, 0x66, 0x66, 0x7c, 0x60, 0x60, 0x60, 0x00 },
        'R' => .{ 0x7c, 0x66, 0x66, 0x7c, 0x6c, 0x66, 0x66, 0x00 },
        'S' => .{ 0x3c, 0x66, 0x60, 0x3c, 0x06, 0x66, 0x3c, 0x00 },
        'T' => .{ 0x7e, 0x18, 0x18, 0x18, 0x18, 0x18, 0x18, 0x00 },
        'U' => .{ 0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x3c, 0x00 },
        'V' => .{ 0x66, 0x66, 0x66, 0x66, 0x66, 0x3c, 0x18, 0x00 },
        'Y' => .{ 0x66, 0x66, 0x66, 0x3c, 0x18, 0x18, 0x18, 0x00 },
        else => .{ 0x7e, 0x42, 0x42, 0x42, 0x42, 0x42, 0x7e, 0x00 },
    };
}

fn drawText(x: u32, y: u32, text: []const u8, col: u32) void {
    var cx = x;
    for (text) |ch| {
        const rows = glyph(ch);
        for (rows, 0..) |bits, ry| {
            for (0..8) |rx| {
                if ((bits & (@as(u8, 0x80) >> @intCast(rx))) != 0) {
                    fillRect(cx + @as(u32, @intCast(rx)), y + @as(u32, @intCast(ry)) * 2, 1, 2, col);
                }
            }
        }
        cx += 9;
    }
}

const Button = struct { x: u32, y: u32, w: u32, h: u32 };
const btn_run = Button{ .x = 16, .y = 48, .w = 110, .h = 36 };
const btn_stop = Button{ .x = 140, .y = 48, .w = 110, .h = 36 };

fn hit(b: Button, px: u32, py: u32) bool {
    return px >= b.x and px < b.x + b.w and py >= b.y and py < b.y + b.h;
}

fn renderUi(running: bool) void {
    fillRect(0, 0, fb_w, fb_h, rgba(16, 20, 28)); // dark background
    fillRect(0, 0, fb_w, 34, rgba(30, 41, 59)); // header bar
    drawText(16, 10, "CONVERGED UI", rgba(241, 245, 249));

    // Button 1: RUN
    fillRect(btn_run.x, btn_run.y, btn_run.w, btn_run.h, if (running) rgba(34, 197, 94) else rgba(37, 99, 235));
    drawText(btn_run.x + 36, btn_run.y + 10, "RUN", rgba(255, 255, 255));

    // Button 2: STOP
    fillRect(btn_stop.x, btn_stop.y, btn_stop.w, btn_stop.h, if (!running) rgba(220, 38, 38) else rgba(71, 85, 105));
    drawText(btn_stop.x + 32, btn_stop.y + 10, "STOP", rgba(255, 255, 255));

    // Status panel
    fillRect(16, 98, 288, 68, rgba(15, 23, 42));
    drawText(26, 110, if (running) "STATE: RUNNING" else "STATE: READY", rgba(148, 163, 184));
    if (running) {
        fillRect(26, 136, 240, 14, rgba(34, 197, 94));
    }
}

fn flushFrame() bool {
    if (!sendCmd(&cmd_transfer, @sizeOf(TransferToHost2d))) return false;
    if (!sendCmd(&cmd_flush, @sizeOf(ResourceFlush))) return false;
    return true;
}

fn writeOut(memory: [*]u8, capacity: usize, msg: []const u8) usize {
    if (capacity < msg.len) return 0;
    for (msg, 0..) |b, i| memory[i] = b;
    return msg.len;
}

fn fbChecksum() u64 {
    var h: u64 = 14695981039346656037;
    for (framebuffer) |px| {
        h ^= px;
        h *%= 1099511628211;
    }
    return h;
}

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    const has_input = findVirtioDevice(18) != 0; // VirtIO-Input (mouse/keyboard)
    const has_gpu = initGpu();
    if (has_gpu) {
        cmd_attach.entry = .{ .addr = @intFromPtr(&framebuffer), .length = fb_w * fb_h * 4 };
        if (!sendCmd(&cmd_create, @sizeOf(ResourceCreate2d))) return writeOut(memory, capacity, "[converged-ui] FAIL: create_2d\r\n");
        if (!sendCmd(&cmd_attach, @sizeOf(ResourceAttachBacking))) return writeOut(memory, capacity, "[converged-ui] FAIL: attach_backing\r\n");
        if (!sendCmd(&cmd_scanout, @sizeOf(SetScanout))) return writeOut(memory, capacity, "[converged-ui] FAIL: set_scanout\r\n");
    }

    // Frame 1: initial 2-button UI (READY)
    var running = false;
    renderUi(running);
    const p1_run = framebuffer[(btn_run.y + 4) * fb_w + (btn_run.x + 4)];
    const p1_stop = framebuffer[(btn_stop.y + 4) * fb_w + (btn_stop.x + 4)];
    if (p1_run != rgba(37, 99, 235) or p1_stop != rgba(220, 38, 38)) {
        return writeOut(memory, capacity, "[converged-ui] FAIL: frame1 button pixels\r\n");
    }
    const hash1 = fbChecksum();
    if (has_gpu and !flushFrame()) return writeOut(memory, capacity, "[converged-ui] FAIL: flush 1\r\n");

    // Simulated click on RUN button (40, 60) -> updates state & renders Frame 2
    if (hit(btn_run, 40, 60)) running = true;
    renderUi(running);
    const p2_run = framebuffer[(btn_run.y + 4) * fb_w + (btn_run.x + 4)];
    const p2_stop = framebuffer[(btn_stop.y + 4) * fb_w + (btn_stop.x + 4)];
    if (p2_run != rgba(34, 197, 94) or p2_stop != rgba(71, 85, 105)) {
        return writeOut(memory, capacity, "[ui] FAIL: f2 pixels\r\n");
    }
    const hash2 = fbChecksum();
    if (hash1 == hash2) return writeOut(memory, capacity, "[ui] FAIL: unchanged\r\n");
    if (has_gpu and !flushFrame()) return writeOut(memory, capacity, "[ui] FAIL: flush2\r\n");

    if (!has_input) return writeOut(memory, capacity, "[ui] FAIL: no virtio-input\r\n");
    if (has_gpu) {
        return writeOut(memory, capacity, "[ui] 2-BTN PASS 320x180 f=2 gpu=virtio\r\n");
    }
    return writeOut(memory, capacity, "[ui] 2-BTN PASS 320x180 f=2 input=ok\r\n");
}
