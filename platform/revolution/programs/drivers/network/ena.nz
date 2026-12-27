//! Polled ENA network driver for the x86_64 Revolution guest.
//!
//! The admin queue and one host-memory TX/RX queue pair follow the wire
//! layouts in Amazon's ena_admin_defs.h, ena_regs_defs.h and
//! ena_eth_io_defs.h. DMA addresses are identity-mapped physical addresses in
//! the current x86_64 bare-metal boot path.
const std = @import("std");
const net = @import("net_abi");
const pci = @import("pci");

const admin_depth: usize = 32;
const io_depth: usize = 64;
const admin_entry_bytes: usize = 64;
const io_desc_bytes: usize = 16;
const tx_cdesc_bytes = 8;
const rx_cdesc_bytes = 16;
const reg_version: usize = 0x00;
const reg_controller_version: usize = 0x04;
const reg_caps: usize = 0x08;
const reg_aq_base_lo: usize = 0x10;
const reg_aq_base_hi: usize = 0x14;
const reg_aq_caps: usize = 0x18;
const reg_acq_base_lo: usize = 0x20;
const reg_acq_base_hi: usize = 0x24;
const reg_acq_caps: usize = 0x28;
const reg_aq_db: usize = 0x2c;
const reg_aenq_caps: usize = 0x34;
const reg_aenq_base_lo: usize = 0x38;
const reg_aenq_base_hi: usize = 0x3c;
const reg_aenq_head_db: usize = 0x40;
const reg_dev_ctl: usize = 0x54;
const reg_dev_sts: usize = 0x58;

const opcode_create_sq: u8 = 1;
const opcode_create_cq: u8 = 3;
const opcode_get_feature: u8 = 8;
const feature_device_attributes: u8 = 1;
const sq_tx: u8 = 1;
const sq_rx: u8 = 2;

var registers: usize = 0;
var admin_sq_tail: u16 = 0;
var admin_cq_head: u16 = 0;
var admin_sq_phase: u1 = 1;
var admin_cq_phase: u1 = 1;
var admin_command_id: u16 = 0;
var dma_address_width: u6 = 48;
var aenq_head: u16 = 16;
var aenq_phase: u1 = 1;
var tx_sq_tail: u16 = 0;
var tx_sq_phase: u1 = 1;
var tx_cq_head: u16 = 0;
var tx_cq_phase: u1 = 1;
var rx_sq_tail: u16 = 0;
var rx_sq_phase: u1 = 1;
var rx_cq_head: u16 = 0;
var rx_cq_phase: u1 = 1;
var tx_doorbell: usize = 0;
var rx_doorbell: usize = 0;
var tx_in_flight: usize = 0;
var tx_busy: [io_depth]bool = @splat(false);
var tx_next_slot: usize = 0;
var initialized = false;

var admin_sq: [admin_depth][admin_entry_bytes]u8 align(4096) = @splat(@splat(0));
var admin_cq: [admin_depth][admin_entry_bytes]u8 align(4096) = @splat(@splat(0));
var aenq: [16][admin_entry_bytes]u8 align(4096) = @splat(@splat(0));
var tx_sq: [io_depth][io_desc_bytes]u8 align(4096) = @splat(@splat(0));
var tx_cq: [io_depth][tx_cdesc_bytes]u8 align(4096) = @splat(@splat(0));
var rx_sq: [io_depth][io_desc_bytes]u8 align(4096) = @splat(@splat(0));
var rx_cq: [io_depth][rx_cdesc_bytes]u8 align(4096) = @splat(@splat(0));
var tx_buffers: [io_depth][net.max_frame_size]u8 align(4096) = @splat(@splat(0));
var rx_buffers: [io_depth][net.max_frame_size]u8 align(4096) = @splat(@splat(0));

fn readReg(offset: usize) u32 {
    return @as(*volatile const u32, @ptrFromInt(registers + offset)).*;
}

fn writeReg(offset: usize, value: u32) void {
    @as(*volatile u32, @ptrFromInt(registers + offset)).* = value;
}

fn barrier() void {
    asm volatile ("mfence" ::: .{ .memory = true });
}

fn put16(bytes: []u8, offset: usize, value: u16) void {
    std.mem.writeInt(u16, bytes[offset..][0..2], value, .little);
}

fn put32(bytes: []u8, offset: usize, value: u32) void {
    std.mem.writeInt(u32, bytes[offset..][0..4], value, .little);
}

fn get16(bytes: []const u8, offset: usize) u16 {
    return std.mem.readInt(u16, bytes[offset..][0..2], .little);
}

fn get32(bytes: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, bytes[offset..][0..4], .little);
}

fn putDmaAddress(bytes: []u8, offset: usize, address: usize) bool {
    const dma: u64 = address;
    if (dma >> dma_address_width != 0) return false;
    put32(bytes, offset, @truncate(dma));
    put16(bytes, offset + 4, @truncate(dma >> 32));
    return true;
}

fn writeDmaBase(low_offset: usize, address: usize) bool {
    const dma: u64 = address;
    if (dma >> dma_address_width != 0) return false;
    writeReg(low_offset, @truncate(dma));
    writeReg(low_offset + 4, @truncate(dma >> 32));
    return true;
}

fn adminCommand(command: *[admin_entry_bytes]u8, response: *[admin_entry_bytes]u8) bool {
    const slot: usize = admin_sq_tail % admin_depth;
    put16(command, 0, admin_command_id);
    command[3] = admin_sq_phase;
    admin_sq[slot] = command.*;
    barrier();
    admin_sq_tail +%= 1;
    if (admin_sq_tail % admin_depth == 0) admin_sq_phase ^= 1;
    writeReg(reg_aq_db, admin_sq_tail);

    var attempt: u32 = 0;
    while (attempt < 10_000_000) : (attempt += 1) {
        const completion = &admin_cq[admin_cq_head % admin_depth];
        if (@as(*const volatile u8, &completion[3]).* & 1 != admin_cq_phase) {
            asm volatile ("pause");
            continue;
        }
        barrier();
        if (get16(completion, 0) != admin_command_id or completion[2] != 0) return false;
        response.* = completion.*;
        admin_cq_head +%= 1;
        if (admin_cq_head % admin_depth == 0) admin_cq_phase ^= 1;
        admin_command_id = (admin_command_id + 1) % @as(u16, @intCast(admin_depth));
        return true;
    }
    return false;
}

fn resetDevice() bool {
    const caps = readReg(reg_caps);
    const timeout_ticks = (caps >> 1) & 0x1f;
    if (timeout_ticks == 0 or (readReg(reg_dev_sts) & 1) == 0) return false;
    if (readReg(reg_controller_version) < 1) return false;

    writeReg(reg_dev_ctl, 1); // DEV_RESET, normal reset reason 0.
    var attempt: u32 = 0;
    while (attempt < 20_000_000) : (attempt += 1) {
        if (readReg(reg_dev_sts) & 0x08 != 0) break;
        asm volatile ("pause");
    }
    if (attempt == 20_000_000) return false;
    writeReg(reg_dev_ctl, 0);
    attempt = 0;
    while (attempt < 20_000_000) : (attempt += 1) {
        const status = readReg(reg_dev_sts);
        if (status & 0x08 == 0) return status & 1 != 0;
        asm volatile ("pause");
    }
    return false;
}

fn pollAenq() void {
    var processed = false;
    while (true) {
        const event = &aenq[aenq_head % aenq.len];
        if (event[4] & 1 != aenq_phase) break;
        barrier();
        aenq_head +%= 1;
        if (aenq_head % aenq.len == 0) aenq_phase ^= 1;
        processed = true;
    }
    if (processed) {
        barrier();
        writeReg(reg_aenq_head_db, aenq_head);
    }
}

fn getDeviceAttributes(bus: *net.NetworkBus) bool {
    var command: [admin_entry_bytes]u8 = @splat(0);
    var response: [admin_entry_bytes]u8 = @splat(0);
    command[2] = opcode_get_feature;
    command[17] = feature_device_attributes;
    if (!adminCommand(&command, &response)) return false;
    // ACQ common descriptor is 8 bytes; mac_addr is byte 24 in the feature.
    @memcpy(&bus.local_mac, response[32..38]);
    return bus.local_mac[0] & 1 == 0 and !std.mem.allEqual(u8, &bus.local_mac, 0);
}

fn createCompletionQueue(descriptors: usize, comptime entry_bytes: usize) ?u16 {
    var command: [admin_entry_bytes]u8 = @splat(0);
    var response: [admin_entry_bytes]u8 = @splat(0);
    command[2] = opcode_create_cq;
    command[5] = entry_bytes / 4;
    put16(&command, 6, io_depth);
    if (!putDmaAddress(&command, 12, descriptors)) return null;
    if (!adminCommand(&command, &response)) return null;
    return get16(&response, 8);
}

fn createSubmissionQueue(direction: u8, cq_id: u16, descriptors: usize) ?usize {
    var command: [admin_entry_bytes]u8 = @splat(0);
    var response: [admin_entry_bytes]u8 = @splat(0);
    command[2] = opcode_create_sq;
    command[4] = direction << 5;
    command[6] = 1; // Host-memory placement, one completion per descriptor.
    command[7] = 1; // Physically contiguous DMA ring.
    put16(&command, 8, cq_id);
    put16(&command, 10, io_depth);
    if (!putDmaAddress(&command, 12, descriptors)) return null;
    if (!adminCommand(&command, &response)) return null;
    const doorbell_offset = get32(&response, 12);
    if (doorbell_offset == 0 or doorbell_offset > 0x100000) return null;
    return doorbell_offset;
}

fn postReceive(req_id: usize) void {
    const slot = @as(usize, rx_sq_tail) % io_depth;
    const address = @intFromPtr(&rx_buffers[req_id]);
    const descriptor = &rx_sq[slot];
    @memset(descriptor, 0);
    put16(descriptor, 0, net.max_frame_size);
    descriptor[3] = @as(u8, rx_sq_phase) | 0x3c; // First, last, completion requested, mandatory bit 5.
    put16(descriptor, 4, @intCast(req_id));
    put32(descriptor, 8, @truncate(address));
    put16(descriptor, 12, @truncate(address >> 32));
    rx_sq_tail +%= 1;
    if (rx_sq_tail % io_depth == 0) rx_sq_phase ^= 1;
}

fn initialize(bus: *net.NetworkBus) bool {
    const host = pci.Host.openWithRsdp(bus.acpi_rsdp) orelse {
        bus.driver_error = 1;
        return false;
    };
    const device = host.findClass(0x02, null) orelse {
        bus.driver_error = 2;
        return false;
    };
    if (device.vendor != 0x1d0f or
        (device.id != 0x0ec2 and device.id != 0x1ec2 and device.id != 0xec20 and device.id != 0xec21))
    {
        bus.driver_error = 3;
        bus.driver_value = (@as(u32, device.vendor) << 16) | device.id;
        return false;
    }
    if (!device.enableMemoryAndBusMaster()) {
        bus.driver_error = 4;
        return false;
    }
    const bar = device.bar(0) orelse {
        bus.driver_error = 5;
        return false;
    };
    if (bar == 0 or bar > std.math.maxInt(usize) or bar + 0x100 > std.math.maxInt(usize) or !pci.mapMmio(bar)) {
        bus.driver_error = 6;
        return false;
    }
    registers = @intCast(bar);
    bus.driver_value = readReg(reg_version);
    if (!resetDevice()) {
        bus.driver_error = 7;
        bus.driver_value = readReg(reg_dev_sts);
        return false;
    }
    const dma_width: u8 = @truncate(readReg(reg_caps) >> 8);
    if (dma_width < 32 or dma_width > 48) {
        bus.driver_error = 8;
        bus.driver_value = dma_width;
        return false;
    }
    dma_address_width = @intCast(dma_width);

    @memset(&admin_sq, @splat(0));
    @memset(&admin_cq, @splat(0));
    admin_sq_tail = 0;
    admin_cq_head = 0;
    admin_sq_phase = 1;
    admin_cq_phase = 1;
    admin_command_id = 0;
    if (!writeDmaBase(reg_aq_base_lo, @intFromPtr(&admin_sq)) or
        !writeDmaBase(reg_acq_base_lo, @intFromPtr(&admin_cq)) or
        !writeDmaBase(reg_aenq_base_lo, @intFromPtr(&aenq)))
    {
        bus.driver_error = 9;
        return false;
    }
    writeReg(reg_aq_caps, (@as(u32, admin_entry_bytes) << 16) | admin_depth);
    writeReg(reg_acq_caps, (@as(u32, admin_entry_bytes) << 16) | admin_depth);
    writeReg(reg_aenq_caps, (@as(u32, admin_entry_bytes) << 16) | aenq.len);
    aenq_head = @intCast(aenq.len);
    aenq_phase = 1;
    writeReg(reg_aenq_head_db, aenq_head);

    if (!getDeviceAttributes(bus)) {
        bus.driver_error = 10;
        return false;
    }
    const tx_cq_id = createCompletionQueue(@intFromPtr(&tx_cq), tx_cdesc_bytes) orelse {
        bus.driver_error = 11;
        return false;
    };
    tx_doorbell = createSubmissionQueue(sq_tx, tx_cq_id, @intFromPtr(&tx_sq)) orelse {
        bus.driver_error = 12;
        return false;
    };
    const rx_cq_id = createCompletionQueue(@intFromPtr(&rx_cq), rx_cdesc_bytes) orelse {
        bus.driver_error = 13;
        return false;
    };
    rx_doorbell = createSubmissionQueue(sq_rx, rx_cq_id, @intFromPtr(&rx_sq)) orelse {
        bus.driver_error = 14;
        return false;
    };

    tx_sq_tail = 0;
    tx_sq_phase = 1;
    tx_cq_head = 0;
    tx_cq_phase = 1;
    rx_sq_tail = 0;
    rx_sq_phase = 1;
    rx_cq_head = 0;
    rx_cq_phase = 1;
    tx_in_flight = 0;
    tx_busy = @splat(false);
    tx_next_slot = 0;
    for (0..io_depth - 1) |slot| postReceive(slot);
    barrier();
    @as(*volatile u32, @ptrFromInt(registers + rx_doorbell)).* = rx_sq_tail;
    bus.eni = true;
    bus.link_ready = true;
    return true;
}

fn pollTransmit(bus: *net.NetworkBus) void {
    while (true) {
        const completion = &tx_cq[tx_cq_head % io_depth];
        if (@as(*const volatile u8, &completion[3]).* & 1 != tx_cq_phase) break;
        barrier();
        const req_id = get16(completion, 0);
        if (req_id < io_depth and tx_busy[req_id]) {
            tx_busy[req_id] = false;
            if (tx_in_flight > 0) tx_in_flight -= 1;
            bus.transmitted +%= 1;
        } else {
            bus.dropped +%= 1;
        }
        tx_cq_head +%= 1;
        if (tx_cq_head % io_depth == 0) tx_cq_phase ^= 1;
    }

    var submitted = false;
    while (tx_in_flight < io_depth - 1) {
        var found: ?usize = null;
        for (0..io_depth) |delta| {
            const slot = (tx_next_slot + delta) % io_depth;
            if (!tx_busy[slot]) {
                found = slot;
                break;
            }
        }
        const slot = found orelse break;
        const frame = bus.tx.pop() orelse break;
        if (frame.len == 0 or frame.len > net.max_frame_size) {
            bus.dropped +%= 1;
            continue;
        }
        @memcpy(tx_buffers[slot][0..frame.len], frame);
        const descriptor_slot = @as(usize, tx_sq_tail) % io_depth;
        const address = @intFromPtr(&tx_buffers[slot]);
        const descriptor = &tx_sq[descriptor_slot];
        @memset(descriptor, 0);
        const req_id: u16 = @intCast(slot);
        const len_ctrl: u32 = @as(u32, @intCast(frame.len)) |
            (@as(u32, req_id >> 10) << 16) |
            (@as(u32, tx_sq_phase) << 24) | (1 << 26) | (1 << 27) | (1 << 28);
        put32(descriptor, 0, len_ctrl);
        put32(descriptor, 4, @as(u32, req_id & 0x03ff) << 22);
        put32(descriptor, 8, @truncate(address));
        put32(descriptor, 12, @truncate(address >> 32));
        tx_busy[slot] = true;
        tx_in_flight += 1;
        tx_next_slot = (slot + 1) % io_depth;
        tx_sq_tail +%= 1;
        if (tx_sq_tail % io_depth == 0) tx_sq_phase ^= 1;
        submitted = true;
    }
    if (submitted) {
        barrier();
        @as(*volatile u32, @ptrFromInt(registers + tx_doorbell)).* = tx_sq_tail;
    }
}

fn pollReceive(bus: *net.NetworkBus) void {
    var reposted = false;
    while (true) {
        const completion = &rx_cq[rx_cq_head % io_depth];
        const status = @as(*align(1) const volatile u32, @ptrCast(completion)).*;
        if ((status >> 24) & 1 != rx_cq_phase) break;
        barrier();
        const length: usize = get16(completion, 4);
        const req_id: usize = get16(completion, 6);
        const packet_offset: usize = completion[14];
        if (req_id < io_depth and status & (1 << 26) != 0 and status & (1 << 27) != 0 and
            packet_offset <= net.max_frame_size and length <= net.max_frame_size - packet_offset)
        {
            const frame = rx_buffers[req_id][packet_offset .. packet_offset + length];
            if (bus.rx.push(frame)) bus.received +%= 1 else bus.dropped +%= 1;
            postReceive(req_id);
            reposted = true;
        } else {
            bus.dropped +%= 1;
            if (req_id < io_depth) {
                postReceive(req_id);
                reposted = true;
            }
        }
        rx_cq_head +%= 1;
        if (rx_cq_head % io_depth == 0) rx_cq_phase ^= 1;
    }
    if (reposted) {
        barrier();
        @as(*volatile u32, @ptrFromInt(registers + rx_doorbell)).* = rx_sq_tail;
    }
}

/// One cooperative polled step; frames are exchanged through NetworkBus.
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
    pollAenq();
    pollReceive(bus);
    pollTransmit(bus);
    return 1;
}
