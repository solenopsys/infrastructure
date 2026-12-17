const std = @import("std");
const builtin = @import("builtin");
const storage = @import("storage_abi");
const ipc = @import("ipc_abi");
const abi = @import("revolution-abi");

const queue_size: usize = 8;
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
var initialized = false;
var flush_supported = false;
var request_in_flight = false;
var last_used: u16 = 0;
var router_initialized = false;
var router_request_in_flight = false;
var router_request: ?ipc.Message = null;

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
    for (0..32) |slot| {
        const candidate = if (builtin.cpu.arch == .x86_64)
            0xfeb0_0000 + slot * 0x200
        else
            0x0a00_0000 + slot * 0x200;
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

fn prepareRequest(message: ipc.Message, data: ?[*]u8) bool {
    if (message.kind == ipc.Kind.disk_flush) {
        if (!flush_supported or message.block_id != 0 or message.length != 0 or
            message.offset != 0 or message.aux != 0) return false;
        request_header = .{ .kind = request_flush };
        descriptors[1] = .{ .address = @intFromPtr(&request_status), .length = 1, .flags = descriptor_write };
        return true;
    }

    const is_read = message.kind == ipc.Kind.disk_read;
    if ((!is_read and message.kind != ipc.Kind.disk_write) or message.length == 0 or
        message.length > 1024 * 1024 or message.length % 512 != 0) return false;
    const data_ptr = data orelse return false;
    const sector = message.aux;
    const sectors: u64 = message.length / 512;
    const capacity: u64 = @as(u64, readReg(0x100)) | (@as(u64, readReg(0x104)) << 32);
    if (sector > capacity or sectors > capacity - sector) return false;

    request_header = .{ .kind = if (is_read) request_read else request_write, .sector = sector };
    descriptors[1] = .{
        .address = @intFromPtr(data_ptr),
        .length = message.length,
        .flags = descriptor_next | if (is_read) descriptor_write else 0,
        .next = 2,
    };
    descriptors[2] = .{ .address = @intFromPtr(&request_status), .length = 1, .flags = descriptor_write };
    return true;
}

fn submitRouterRequest(bus: *storage.BuddyBlocksSystemBus, message: ipc.Message) bool {
    const data = if (message.block_id != 0)
        ipc.getBlock(&bus.router, message.block_id, ipc.Program.disk, message.offset, message.length)
    else
        null;
    if (!prepareRequest(message, if (data) |bytes| bytes.ptr else null)) return false;
    submitPrepared(message);
    return true;
}

fn submitPrepared(message: ipc.Message) void {
    request_status = 0xff;
    descriptors[0] = .{ .address = @intFromPtr(&request_header), .length = @sizeOf(RequestHeader), .flags = descriptor_next, .next = 1 };
    available.ring[available.index % queue_size] = 0;
    deviceWriteBarrier();
    available.index +%= 1;
    deviceWriteBarrier();
    writeReg(0x050, 0);
    router_request = message;
    router_request_in_flight = true;
}

fn runRouter(bus: *storage.BuddyBlocksSystemBus) usize {
    if (router_request_in_flight) {
        const used_index = @as(*volatile u16, @ptrCast(&used.index)).*;
        if (last_used == used_index) return 1;
        deviceReadBarrier();
        last_used +%= 1;
        router_request_in_flight = false;
        if (router_request) |message| replyRouter(bus, message, request_status);
        router_request = null;
        return 1;
    }
    const message = ipc.receive(&bus.router, ipc.Program.disk) orelse return 1;
    if (!submitRouterRequest(bus, message)) replyRouter(bus, message, 1);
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

fn handleNative(call: *const abi.rutine.Call) usize {
    if (!call.valid() or call.endpoint != ipc.Program.disk) return 0;
    const message = call.message;
    if (message.flags & ipc.delivery_error != 0) return 1;
    if (!native_ready) {
        native_ready = initializeDevice() == 0;
        if (!native_ready) return nativeReply(call, message, 1, 0);
    }
    if (message.kind == ipc.Kind.disk_poll) {
        if (message.source != call.endpoint) return 1;
        const pending = router_request orelse return 1;
        const used_index = @as(*volatile u16, @ptrCast(&used.index)).*;
        if (last_used == used_index) return nativePoll(call);
        deviceReadBarrier();
        last_used +%= 1;
        router_request = null;
        router_request_in_flight = false;
        return nativeReply(call, pending, request_status, 0);
    }
    if (message.kind == ipc.Kind.disk_capacity) {
        const capacity = @as(u64, readReg(0x100)) | (@as(u64, readReg(0x104)) << 32);
        return nativeReply(call, message, 0, capacity);
    }
    if (router_request_in_flight) return nativeReply(call, message, 1, 0);
    const data = if (message.block_id != 0) call.operations.block(call.token, &message) else null;
    if (!prepareRequest(message, data)) return nativeReply(call, message, 1, 0);
    if (nativePoll(call) == 0) return 0;
    submitPrepared(message);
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
