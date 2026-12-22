const std = @import("std");
const builtin = @import("builtin");
const storage = @import("storage_abi");
const ipc = @import("ipc_abi");
const abi = @import("revolution-abi");
const dma_ring = @import("dma_ring");
const device_config = @import("device_config");

const max_in_flight: usize = 32;
const descriptors_per_slot: usize = 3;
const queue_size: usize = 128; // power of two >= max_in_flight * descriptors_per_slot (96)
const block_sectors: u64 = storage.block_size / 512;
const descriptor_next: u16 = 1;
const descriptor_write: u16 = 2;
const request_read: u32 = 0;
const request_write: u32 = 1;
const request_flush: u32 = 4;
const feature_flush: u32 = 1 << 9;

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
const RequestHeader = extern struct {
    kind: u32 = request_read,
    reserved: u32 = 0,
    sector: u64 = 0,
};

var mmio_base: usize = 0;
var descriptors: [queue_size]Descriptor align(16) = @splat(.{});
var available: Available align(2) = .{};
var used: Used align(4) = .{};
var request_header: RequestHeader align(16) = .{};
var request_status: u8 = 0xff;
var slot_headers: [max_in_flight]RequestHeader align(16) = @splat(.{});
var slot_statuses: [max_in_flight]u8 align(16) = @splat(0xff);
var dma_queue: dma_ring.DmaQueue(max_in_flight, ipc.Message) = .{};
var initialized = false;
var flush_supported = false;
var request_in_flight = false;
var last_used: u16 = 0;
var router_initialized = false;
var poll_armed = false;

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
fn deviceReadBarrier() void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile ("dmb oshld" ::: .{ .memory = true });
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile ("mfence" ::: .{ .memory = true });
    } else {
        asm volatile ("fence r, rw" ::: .{ .memory = true });
    }
}
fn deviceWriteBarrier() void {
    if (builtin.cpu.arch == .aarch64) {
        asm volatile ("dmb oshst" ::: .{ .memory = true });
    } else if (builtin.cpu.arch == .x86_64) {
        asm volatile ("mfence" ::: .{ .memory = true });
    } else {
        asm volatile ("fence rw, w" ::: .{ .memory = true });
    }
}

fn findDevice() bool {
    for (0..device_config.mmio_slot_count) |slot| {
        const candidate = device_config.mmio_base + slot * device_config.mmio_stride;
        const magic: *volatile u32 = @ptrFromInt(candidate);
        const version: *volatile u32 = @ptrFromInt(candidate + 4);
        const device_id: *volatile u32 = @ptrFromInt(candidate + 8);
        if (magic.* == 0x7472_6976 and version.* >= 2 and device_id.* == 2) {
            mmio_base = candidate;
            return true;
        }
    }
    return false;
}

fn initializeDevice() u8 {
    if (!findDevice()) return 1;

    writeReg(0x070, 0);
    writeReg(0x070, 1); // ACKNOWLEDGE
    writeReg(0x070, 3); // DRIVER

    // VERSION_1 is required. Routed clients can flush when the device offers it.
    writeReg(0x014, 0);
    const low_features = readReg(0x010) & feature_flush;
    flush_supported = low_features != 0;
    writeReg(0x024, 0);
    writeReg(0x020, low_features);
    writeReg(0x014, 1);
    const high_features = readReg(0x010);
    writeReg(0x024, 1);
    writeReg(0x020, high_features & 1);
    if (high_features & 1 == 0) {
        return 2;
    }

    writeReg(0x070, 11); // ACKNOWLEDGE | DRIVER | FEATURES_OK
    if (readReg(0x070) & 8 == 0) {
        return 3;
    }

    writeReg(0x030, 0);
    if (readReg(0x034) < 3) {
        return 4;
    }
    writeReg(0x038, queue_size);
    writeAddress(0x080, @intFromPtr(&descriptors));
    writeAddress(0x090, @intFromPtr(&available));
    writeAddress(0x0a0, @intFromPtr(&used));
    writeReg(0x044, 1);

    writeReg(0x070, 15); // ACKNOWLEDGE | DRIVER | FEATURES_OK | DRIVER_OK
    return 0;
}

fn initialize(bus: *storage.StorageBus) bool {
    const error_code = initializeDevice();
    if (error_code != 0) {
        bus.driver_error = error_code;
        return false;
    }
    bus.driver_ready = true;
    return true;
}

fn initializeRouter(bus: *storage.BuddyBlocksSystemBus) bool {
    const error_code = initializeDevice();
    if (error_code != 0) {
        bus.error_code = error_code;
        return false;
    }
    if (!ipc.register(&bus.router, ipc.Program.disk)) {
        bus.error_code = 5;
        return false;
    }
    return true;
}

fn submitRead(bus: *storage.StorageBus) bool {
    if (bus.block_index > std.math.maxInt(u64) / block_sectors) return false;
    const sector = bus.block_index * block_sectors;
    const capacity: u64 = @as(u64, readReg(0x100)) | (@as(u64, readReg(0x104)) << 32);
    if (sector > capacity or block_sectors > capacity - sector) return false;

    request_header = .{ .kind = request_read, .sector = sector };
    request_status = 0xff;
    descriptors[0] = .{
        .address = @intFromPtr(&request_header),
        .length = @sizeOf(RequestHeader),
        .flags = descriptor_next,
        .next = 1,
    };
    descriptors[1] = .{
        .address = @intFromPtr(&bus.data),
        .length = storage.block_size,
        .flags = descriptor_next | descriptor_write,
        .next = 2,
    };
    descriptors[2] = .{
        .address = @intFromPtr(&request_status),
        .length = 1,
        .flags = descriptor_write,
    };
    available.ring[available.index % queue_size] = 0;
    available.index +%= 1;
    deviceWriteBarrier();
    writeReg(0x050, 0);
    request_in_flight = true;
    return true;
}

fn replyRouter(bus: *storage.BuddyBlocksSystemBus, message: ipc.Message, status: u32) void {
    _ = ipc.send(&bus.router, .{
        .source = ipc.Program.disk,
        .target = message.source,
        .kind = ipc.Kind.disk_complete,
        .request_id = message.request_id,
        .block_id = message.block_id,
        .status = status,
    });
}

fn prepareSlot(slot: u16, message: ipc.Message, data: ?[*]u8) bool {
    const base: usize = @as(usize, slot) * descriptors_per_slot;
    const d0: *volatile Descriptor = @ptrCast(&descriptors[base]);
    const d1: *volatile Descriptor = @ptrCast(&descriptors[base + 1]);
    const d2: *volatile Descriptor = @ptrCast(&descriptors[base + 2]);
    const hdr: *volatile RequestHeader = @ptrCast(&slot_headers[slot]);
    const st: *volatile u8 = @ptrCast(&slot_statuses[slot]);

    if (message.kind == ipc.Kind.disk_flush) {
        if (!flush_supported or message.block_id != 0 or message.length != 0 or
            message.offset != 0 or message.aux != 0) return false;
        hdr.* = .{ .kind = request_flush };
        st.* = 0xff;
        d0.* = .{ .address = @intFromPtr(&slot_headers[slot]), .length = @sizeOf(RequestHeader), .flags = descriptor_next, .next = @intCast(base + 1) };
        d1.* = .{ .address = @intFromPtr(&slot_statuses[slot]), .length = 1, .flags = descriptor_write };
        return true;
    }

    const is_read = message.kind == ipc.Kind.disk_read;
    if ((!is_read and message.kind != ipc.Kind.disk_write) or message.length == 0 or
        message.length > abi.storage.max_block_size or message.length % 512 != 0) return false;
    const data_ptr = data orelse return false;
    const sector = message.aux;
    const sectors: u64 = message.length / 512;
    const capacity: u64 = @as(u64, readReg(0x100)) | (@as(u64, readReg(0x104)) << 32);
    if (sector > capacity or sectors > capacity - sector) return false;

    hdr.* = .{ .kind = if (is_read) request_read else request_write, .sector = sector };
    st.* = 0xff;
    d0.* = .{ .address = @intFromPtr(&slot_headers[slot]), .length = @sizeOf(RequestHeader), .flags = descriptor_next, .next = @intCast(base + 1) };
    d1.* = .{
        .address = @intFromPtr(data_ptr),
        .length = message.length,
        .flags = descriptor_next | if (is_read) descriptor_write else 0,
        .next = @intCast(base + 2),
    };
    d2.* = .{ .address = @intFromPtr(&slot_statuses[slot]), .length = 1, .flags = descriptor_write };
    return true;
}

fn enqueueSlot(slot: u16) void {
    const avail_idx_ptr: *volatile u16 = @ptrCast(&available.index);
    const avail_idx = avail_idx_ptr.*;
    const ring_entry: *volatile u16 = @ptrCast(&available.ring[avail_idx % queue_size]);
    ring_entry.* = @intCast(@as(usize, slot) * descriptors_per_slot);
    deviceWriteBarrier();
    avail_idx_ptr.* = avail_idx +% 1;
}

fn kickDoorbellIfNeeded() void {
    if (dma_queue.takeKick()) {
        deviceWriteBarrier();
        writeReg(0x050, 0);
    }
}

fn drainUsedRouter(bus: *storage.BuddyBlocksSystemBus) void {
    const used_index = @as(*volatile u16, @ptrCast(&used.index)).*;
    if (last_used == used_index) return;
    deviceReadBarrier();
    while (last_used != used_index) {
        const elem: *volatile UsedElement = @ptrCast(&used.ring[last_used % queue_size]);
        const head_desc = elem.id;
        last_used +%= 1;
        const slot: u16 = @intCast(head_desc / descriptors_per_slot);
        const status = @as(*volatile u8, @ptrCast(&slot_statuses[slot])).*;
        if (dma_queue.release(slot)) |message| {
            replyRouter(bus, message, status);
        }
    }
}

fn runRouter(bus: *storage.BuddyBlocksSystemBus) usize {
    drainUsedRouter(bus);
    // Submit up to max_in_flight DMA requests in one batch with a single MMIO kick.
    while (dma_queue.available() > 0) {
        const message = ipc.receive(&bus.router, ipc.Program.disk) orelse break;
        const is_barrier = message.kind == ipc.Kind.disk_flush;
        if (is_barrier and dma_queue.in_flight > 0) {
            // Drain prior writes before submitting flush barrier.
            kickDoorbellIfNeeded();
            while (dma_queue.in_flight > 0) drainUsedRouter(bus);
        }
        const slot = dma_queue.acquire(message, is_barrier) orelse {
            replyRouter(bus, message, 1);
            break;
        };
        const data = if (message.block_id != 0)
            ipc.getBlock(&bus.router, message.block_id, ipc.Program.disk, message.offset, message.length)
        else
            null;
        if (!prepareSlot(slot, message, if (data) |bytes| bytes.ptr else null)) {
            _ = dma_queue.release(slot);
            replyRouter(bus, message, 1);
            continue;
        }
        enqueueSlot(slot);
    }
    kickDoorbellIfNeeded();
    return 1;
}

var native_ready = false;

fn nativeReply(call: *const abi.rutine.Call, request: ipc.Message, status: u32, sectors: u64) usize {
    const response: ipc.Message = .{
        .target = request.source,
        .kind = ipc.Kind.disk_complete,
        .request_id = request.request_id,
        .block_id = request.block_id,
        .status = status,
        .aux = @truncate(sectors),
        .connection_id = @truncate(sectors >> 32),
    };
    return @intFromBool(call.operations.send(call.token, &response) == .ok);
}

fn nativePoll(call: *const abi.rutine.Call) usize {
    const poll: ipc.Message = .{ .target = call.endpoint, .kind = ipc.Kind.disk_poll };
    return @intFromBool(call.operations.send(call.token, &poll) == .ok);
}

fn drainUsedNative(call: *const abi.rutine.Call) void {
    const used_index = @as(*volatile u16, @ptrCast(&used.index)).*;
    if (last_used == used_index) return;
    deviceReadBarrier();
    while (last_used != used_index) {
        const elem: *volatile UsedElement = @ptrCast(&used.ring[last_used % queue_size]);
        const head_desc = elem.id;
        last_used +%= 1;
        const slot: u16 = @intCast(head_desc / descriptors_per_slot);
        const status = @as(*volatile u8, @ptrCast(&slot_statuses[slot])).*;
        if (dma_queue.release(slot)) |pending| {
            _ = nativeReply(call, pending, status, 0);
        }
    }
}

fn handleNative(call: *const abi.rutine.Call) usize {
    if (!call.valid() or call.endpoint != ipc.Program.disk) return 0;
    const message = call.message;
    if (message.flags & ipc.delivery_error != 0) return 1;
    if (!native_ready) {
        native_ready = initializeDevice() == 0;
        if (!native_ready) return nativeReply(call, message, 1, 0);
    }
    drainUsedNative(call);
    if (message.kind == ipc.Kind.disk_poll) {
        if (message.source != call.endpoint) return 1;
        poll_armed = false;
        if (dma_queue.in_flight > 0) {
            poll_armed = nativePoll(call) != 0;
        }
        return 1;
    }
    if (message.kind == ipc.Kind.disk_capacity) {
        const capacity = @as(u64, readReg(0x100)) | (@as(u64, readReg(0x104)) << 32);
        return nativeReply(call, message, 0, capacity);
    }
    const is_barrier = message.kind == ipc.Kind.disk_flush;
    if (is_barrier and dma_queue.in_flight > 0) {
        while (dma_queue.in_flight > 0) drainUsedNative(call);
    }
    const slot = dma_queue.acquire(message, is_barrier) orelse return nativeReply(call, message, 1, 0);
    const data = if (message.block_id != 0) call.operations.block(call.token, &message) else null;
    if (!prepareSlot(slot, message, data)) {
        _ = dma_queue.release(slot);
        return nativeReply(call, message, 1, 0);
    }
    enqueueSlot(slot);
    kickDoorbellIfNeeded();
    if (!poll_armed) {
        poll_armed = nativePoll(call) != 0;
    }
    return 1;
}

/// Cooperative virtio-blk driver for 4 KiB legacy reads, routed I/O up to 1 MiB, and flush.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity == @sizeOf(abi.rutine.Call)) return handleNative(@ptrCast(@alignCast(memory)));
    if (capacity >= @sizeOf(storage.BuddyBlocksSystemBus)) {
        const router_bus: *storage.BuddyBlocksSystemBus = @ptrCast(@alignCast(memory));
        if (!router_initialized) {
            router_initialized = true;
            if (!initializeRouter(router_bus)) return 0;
        }
        return runRouter(router_bus);
    }
    const bus: *storage.StorageBus = if (capacity >= @sizeOf(storage.StorageBus)) @ptrCast(@alignCast(memory)) else return 0;
    if (bus.magic != storage.storage_magic) return 0;
    if (!initialized) {
        initialized = true;
        if (!initialize(bus)) {
            bus.driver_failed = true;
            return 0;
        }
    }

    if (request_in_flight) {
        deviceReadBarrier();
        const used_index = @as(*volatile u16, @ptrCast(&used.index)).*;
        if (last_used == used_index) return 1;
        last_used +%= 1;
        request_in_flight = false;
        bus.status = request_status;
        bus.bytes_read = if (request_status == 0) storage.block_size else 0;
        bus.completed_id = bus.request_id;
        bus.request_ready = false;
        return 1;
    }

    if (bus.request_ready and bus.request_id != bus.completed_id) {
        if (!submitRead(bus)) {
            bus.status = 1;
            bus.bytes_read = 0;
            bus.completed_id = bus.request_id;
            bus.request_ready = false;
        }
    }
    return 1;
}
