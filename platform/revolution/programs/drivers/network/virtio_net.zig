const builtin = @import("builtin");
const net = @import("net_abi");
const device_config = @import("device_config");

var mmio_base: usize = 0;
const queue_size: usize = net.ring_capacity;
const max_virtio_header_size: usize = 12;
var virtio_header_size: usize = 10;
const buffer_size = max_virtio_header_size + net.max_frame_size;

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

var rx_descriptors: [queue_size]Descriptor align(16) = @splat(.{});
var rx_available: Available align(2) = .{};
var rx_used: Used align(4) = .{};
var rx_buffers: [queue_size][buffer_size]u8 align(16) = @splat(@splat(0));
var tx_descriptors: [queue_size]Descriptor align(16) = @splat(.{});
var tx_available: Available align(2) = .{};
var tx_used: Used align(4) = .{};
var tx_buffers: [queue_size][buffer_size]u8 align(16) = @splat(@splat(0));
var initialized = false;
var tx_next_slot: usize = 0;
var tx_in_flight: usize = 0;
var last_rx_used: u16 = 0;
var last_tx_used: u16 = 0;

fn reg(offset: usize) *volatile u32 {
    return @ptrFromInt(mmio_base + offset);
}

fn readReg(offset: usize) u32 {
    return reg(offset).*;
}

fn writeReg(offset: usize, value: u32) void {
    reg(offset).* = value;
}

fn writeAddress(low_offset: usize, address: u64) void {
    writeReg(low_offset, @truncate(address));
    writeReg(low_offset + 4, @truncate(address >> 32));
}

fn configureQueue(index: u32, descriptors: u64, available: u64, used: u64) bool {
    writeReg(0x030, index);
    if (readReg(0x034) < queue_size) return false;
    writeReg(0x038, queue_size);
    writeAddress(0x080, descriptors);
    writeAddress(0x090, available);
    writeAddress(0x0a0, used);
    writeReg(0x044, 1);
    return true;
}

fn initialize(bus: *net.NetworkBus) bool {
    for (0..device_config.mmio_slot_count) |slot| {
        const candidate = device_config.mmio_base + slot * device_config.mmio_stride;
        const magic: *volatile u32 = @ptrFromInt(candidate);
        const version: *volatile u32 = @ptrFromInt(candidate + 4);
        const device_id: *volatile u32 = @ptrFromInt(candidate + 8);
        if (magic.* == 0x7472_6976 and version.* >= 2 and device_id.* == 1) {
            mmio_base = candidate;
            break;
        }
    }
    if (mmio_base == 0) {
        bus.driver_error = 1;
        bus.driver_value = 0;
        return false;
    }

    writeReg(0x070, 0);
    writeReg(0x070, 1); // ACKNOWLEDGE
    writeReg(0x070, 3); // DRIVER

    writeReg(0x014, 0);
    const low_features = readReg(0x010);
    const mergeable_rx = low_features & (1 << 15) != 0;
    writeReg(0x024, 0);
    writeReg(0x020, if (mergeable_rx) 1 << 15 else 0);
    writeReg(0x014, 1);
    bus.driver_value = readReg(0x010);
    if ((bus.driver_value & 1) == 0) {
        bus.driver_error = 4;
        return false;
    } // VIRTIO_F_VERSION_1
    writeReg(0x024, 1);
    writeReg(0x020, 1);
    virtio_header_size = if (mergeable_rx) max_virtio_header_size else 10;

    writeReg(0x070, 11); // ACKNOWLEDGE | DRIVER | FEATURES_OK
    bus.driver_value = readReg(0x070);
    if ((bus.driver_value & 8) == 0) {
        bus.driver_error = 5;
        return false;
    }

    for (0..queue_size) |index| {
        rx_descriptors[index] = .{
            .address = @intFromPtr(&rx_buffers[index]),
            .length = buffer_size,
            .flags = 2, // device writes this buffer
        };
        rx_available.ring[index] = @intCast(index);
    }
    rx_available.index = queue_size;

    if (!configureQueue(0, @intFromPtr(&rx_descriptors), @intFromPtr(&rx_available), @intFromPtr(&rx_used))) {
        bus.driver_error = 6;
        bus.driver_value = readReg(0x034);
        return false;
    }
    if (!configureQueue(1, @intFromPtr(&tx_descriptors), @intFromPtr(&tx_available), @intFromPtr(&tx_used))) {
        bus.driver_error = 7;
        bus.driver_value = readReg(0x034);
        return false;
    }
    writeReg(0x070, 15); // ACKNOWLEDGE | DRIVER | FEATURES_OK | DRIVER_OK
    const mac_low = readReg(0x100);
    const mac_high = readReg(0x104);
    inline for (0..4) |index| bus.local_mac[index] = @truncate(mac_low >> (index * 8));
    inline for (0..2) |index| bus.local_mac[index + 4] = @truncate(mac_high >> (index * 8));
    writeReg(0x050, 0); // publish receive buffers
    bus.link_ready = true;
    return true;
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

fn pollReceive(bus: *net.NetworkBus) void {
    deviceReadBarrier();
    const available_index = @as(*volatile u16, @ptrCast(&rx_used.index)).*;
    var received_any = false;
    var avail_idx = @as(*volatile u16, @ptrCast(&rx_available.index)).*;
    while (last_rx_used != available_index) : (last_rx_used +%= 1) {
        received_any = true;
        const element = @as(*volatile UsedElement, @ptrCast(&rx_used.ring[last_rx_used % queue_size])).*;
        const id: usize = element.id;
        if (id >= queue_size) {
            bus.dropped +%= 1;
            continue;
        }
        const received_length: usize = element.length;
        if (received_length >= virtio_header_size and received_length <= buffer_size) {
            const frame = rx_buffers[id][virtio_header_size..received_length];
            if (bus.rx.push(frame)) bus.received +%= 1 else bus.dropped +%= 1;
        } else bus.dropped +%= 1;

        @as(*volatile u16, @ptrCast(&rx_available.ring[avail_idx % queue_size])).* = @intCast(id);
        avail_idx +%= 1;
    }
    if (received_any) {
        deviceWriteBarrier();
        @as(*volatile u16, @ptrCast(&rx_available.index)).* = avail_idx;
        deviceWriteBarrier();
        writeReg(0x050, 0);
    }
}

fn pollTransmit(bus: *net.NetworkBus) void {
    deviceReadBarrier();
    const used_index = @as(*volatile u16, @ptrCast(&tx_used.index)).*;
    while (last_tx_used != used_index) : (last_tx_used +%= 1) {
        if (tx_in_flight > 0) tx_in_flight -= 1;
        bus.transmitted +%= 1;
    }

    var submitted: usize = 0;
    var avail_idx = @as(*volatile u16, @ptrCast(&tx_available.index)).*;
    while (tx_in_flight < queue_size) {
        const frame = bus.tx.pop() orelse break;
        if (frame.len > net.max_frame_size) {
            bus.dropped +%= 1;
            continue;
        }
        const slot = tx_next_slot;
        tx_next_slot = (tx_next_slot + 1) % queue_size;
        @memset(tx_buffers[slot][0..virtio_header_size], 0);
        @memcpy(tx_buffers[slot][virtio_header_size..][0..frame.len], frame);
        @as(*volatile Descriptor, @ptrCast(&tx_descriptors[slot])).* = .{
            .address = @intFromPtr(&tx_buffers[slot]),
            .length = @intCast(virtio_header_size + frame.len),
            .flags = 0,
        };
        @as(*volatile u16, @ptrCast(&tx_available.ring[avail_idx % queue_size])).* = @intCast(slot);
        avail_idx +%= 1;
        tx_in_flight += 1;
        submitted += 1;
    }
    if (submitted > 0) {
        deviceWriteBarrier();
        @as(*volatile u16, @ptrCast(&tx_available.index)).* = avail_idx;
        deviceWriteBarrier();
        writeReg(0x050, 1);
    }
}

/// One cooperative driver step. The image owns the device; applications only
/// exchange Ethernet frames through the shared bus block.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(net.NetworkBus)) return 0;
    const bus: *net.NetworkBus = @ptrCast(@alignCast(memory));
    if (!initialized) {
        initialized = true;
        if (!initialize(bus)) {
            bus.driver_failed = true;
            return 0;
        }
    }
    if (!bus.link_ready) return 0;
    pollReceive(bus);
    pollTransmit(bus);
    return 1;
}
