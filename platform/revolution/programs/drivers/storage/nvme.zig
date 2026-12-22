//! Polled NVMe PCI driver for Revolution's 4 KiB storage and BuddyBlocks ABIs.
//! Implements the admin queue, one I/O queue pair, Identify, Read, Write and Flush.
const std = @import("std");
const abi = @import("revolution-abi");
const storage = @import("storage_abi");
const ipc = @import("ipc_abi");
const pci = @import("pci");

const queue_depth: u16 = 16;
const admin_qid: u16 = 0;
const io_qid: u16 = 1;
const page_bytes: usize = 4096;
const opcode_flush: u8 = 0x00;
const opcode_write: u8 = 0x01;
const opcode_read: u8 = 0x02;
const opcode_create_io_sq: u8 = 0x01;
const opcode_create_io_cq: u8 = 0x05;
const opcode_identify: u8 = 0x06;
const opcode_set_features: u8 = 0x09;
const feature_number_of_queues: u32 = 0x07;

const Command = extern struct {
    opcode: u8 = 0,
    flags: u8 = 0,
    command_id: u16 = 0,
    namespace_id: u32 = 0,
    cdw2: u32 = 0,
    cdw3: u32 = 0,
    metadata: u64 = 0,
    prp1: u64 = 0,
    prp2: u64 = 0,
    cdw10: u32 = 0,
    cdw11: u32 = 0,
    cdw12: u32 = 0,
    cdw13: u32 = 0,
    cdw14: u32 = 0,
    cdw15: u32 = 0,
};
const Completion = extern struct {
    result: u32 = 0,
    reserved: u32 = 0,
    submission_head: u16 = 0,
    submission_id: u16 = 0,
    command_id: u16 = 0,
    status: u16 = 0,
};

var registers: usize = 0;
var doorbell_stride: usize = 4;
var namespace_id: u32 = 1;
var namespace_lba_bytes: u32 = 0;
var namespace_lbas: u64 = 0;
var last_read_word: u64 = 0;
var sq_tail: [2]u16 = @splat(0);
var cq_head: [2]u16 = @splat(0);
var cq_phase: [2]u1 = @splat(1);
var next_command_id: u16 = 1;
var initialized = false;
var init_error: u32 = 0;
var last_admin_status: u16 = 0;

var admin_sq: [queue_depth]Command align(page_bytes) = @splat(.{});
var admin_cq: [queue_depth]Completion align(page_bytes) = @splat(.{});
var io_sq: [queue_depth]Command align(page_bytes) = @splat(.{});
var io_cq: [queue_depth]Completion align(page_bytes) = @splat(.{});
var identify_buffer: [page_bytes]u8 align(page_bytes) = @splat(0);
var data_buffer: [page_bytes]u8 align(page_bytes) = @splat(0);

fn reg32(offset: usize) *volatile u32 {
    return @ptrFromInt(registers + offset);
}
fn reg64(offset: usize) *volatile u64 {
    return @ptrFromInt(registers + offset);
}
fn read32(offset: usize) u32 {
    return reg32(offset).*;
}
fn write32(offset: usize, value: u32) void {
    reg32(offset).* = value;
}
fn doorbell(qid: u16, completion: bool) usize {
    return registers + 0x1000 + (@as(usize, qid) * 2 + @intFromBool(completion)) * doorbell_stride;
}
fn writeDoorbell(qid: u16, completion: bool, value: u16) void {
    const pointer: *volatile u32 = @ptrFromInt(doorbell(qid, completion));
    pointer.* = value;
}
fn barrier() void {
    asm volatile ("mfence" ::: .{ .memory = true });
}

fn pollReady(expected: bool) bool {
    var attempts: u32 = 0;
    while (attempts < 20_000_000) : (attempts += 1) {
        const status = read32(0x1c);
        if (status & 2 != 0) return false; // Controller fatal status.
        if ((status & 1 != 0) == expected) return true;
        asm volatile ("pause");
    }
    return false;
}

fn nextId() u16 {
    const result = next_command_id;
    next_command_id +%= 1;
    return result;
}

fn submitAdmin(command: Command) ?u32 {
    const tail = sq_tail[admin_qid];
    const id = nextId();
    var entry = command;
    entry.command_id = id;
    admin_sq[tail] = entry;
    sq_tail[admin_qid] = (tail + 1) % queue_depth;
    barrier();
    writeDoorbell(admin_qid, false, sq_tail[admin_qid]);
    var attempts: u32 = 0;
    while (attempts < 20_000_000) : (attempts += 1) {
        const head = cq_head[admin_qid];
        const completion: *volatile Completion = &admin_cq[head];
        if (completion.status & 1 == cq_phase[admin_qid]) {
            asm volatile ("lfence" ::: .{ .memory = true });
            const result = completion.result;
            const status_code = if (completion.command_id == id and completion.submission_id == admin_qid) completion.status >> 1 else @as(u16, 0xfffe);
            last_admin_status = status_code;
            cq_head[admin_qid] = (head + 1) % queue_depth;
            if (cq_head[admin_qid] == 0) cq_phase[admin_qid] ^= 1;
            barrier();
            writeDoorbell(admin_qid, true, cq_head[admin_qid]);
            return if (status_code == 0) result else null;
        }
        asm volatile ("pause");
    }
    return null;
}

fn submitIo(command: Command) bool {
    const tail = sq_tail[io_qid];
    const id = nextId();
    var entry = command;
    entry.command_id = id;
    io_sq[tail] = entry;
    sq_tail[io_qid] = (tail + 1) % queue_depth;
    barrier();
    writeDoorbell(io_qid, false, sq_tail[io_qid]);
    var attempts: u32 = 0;
    while (attempts < 20_000_000) : (attempts += 1) {
        const head = cq_head[io_qid];
        const completion: *volatile Completion = &io_cq[head];
        if (completion.status & 1 == cq_phase[io_qid]) {
            asm volatile ("lfence" ::: .{ .memory = true });
            const ok = completion.command_id == id and completion.submission_id == io_qid and completion.status >> 1 == 0;
            cq_head[io_qid] = (head + 1) % queue_depth;
            if (cq_head[io_qid] == 0) cq_phase[io_qid] ^= 1;
            barrier();
            writeDoorbell(io_qid, true, cq_head[io_qid]);
            return ok;
        }
        asm volatile ("pause");
    }
    return false;
}

fn identify(cns: u32, nsid: u32) bool {
    @memset(&identify_buffer, 0);
    return submitAdmin(.{
        .opcode = opcode_identify,
        .namespace_id = nsid,
        .prp1 = @intFromPtr(&identify_buffer),
        .cdw10 = cns,
    }) != null;
}

fn initializeDevice(device: pci.Device) u32 {
    last_admin_status = 0;
    if (!device.enableMemoryAndBusMaster()) return 3;
    const bar = device.bar(0) orelse return 4;
    if (bar == 0 or bar > std.math.maxInt(usize) or bar + 0x1000 > std.math.maxInt(usize)) return 5;
    if (!pci.mapMmio(bar)) return 16;
    registers = @intCast(bar);

    const capabilities = reg64(0x00).*;
    const max_entries: u16 = @truncate(capabilities);
    const minimum_page_shift: u4 = @truncate(capabilities >> 48);
    if (max_entries < queue_depth - 1 or minimum_page_shift != 0) return 6;
    const stride: u4 = @truncate(capabilities >> 32);
    doorbell_stride = @as(usize, 4) << stride;
    if (read32(0x08) == 0) return 7;

    write32(0x14, 0);
    if (!pollReady(false)) return 8;
    @memset(&admin_sq, .{});
    @memset(&admin_cq, .{});
    @memset(&io_sq, .{});
    @memset(&io_cq, .{});
    sq_tail = @splat(0);
    cq_head = @splat(0);
    cq_phase = @splat(1);
    next_command_id = 1;
    write32(0x24, (@as(u32, queue_depth - 1) << 16) | (queue_depth - 1));
    reg64(0x28).* = @intFromPtr(&admin_sq);
    reg64(0x30).* = @intFromPtr(&admin_cq);
    barrier();
    write32(0x14, (4 << 20) | (6 << 16) | 1); // EN, IOSQES=64B, IOCQES=16B.
    if (!pollReady(true)) return 9;

    if (!identify(1, 0)) return 10; // Identify Controller.
    // Nitro stores the EC2 attachment name in the vendor-specific field.
    if (device.vendor == 0x1d0f) {
        const name = std.mem.trim(u8, identify_buffer[3072..3104], " \x00");
        if (!std.mem.eql(u8, name, "sdf") and !std.mem.eql(u8, name, "/dev/sdf")) return 28;
    }
    if (!identify(0, namespace_id)) return 11; // Identify Namespace 1.
    namespace_lbas = std.mem.readInt(u64, identify_buffer[0..8], .little);
    const format_index = identify_buffer[26] & 0x0f;
    const lba_format_offset = 128 + @as(usize, format_index) * 4;
    const lba_shift = identify_buffer[lba_format_offset + 2];
    if (lba_shift < 9 or lba_shift > 12) return 12;
    namespace_lba_bytes = @as(u32, 1) << @intCast(lba_shift);

    // Controllers may expose only the admin queue until Number of Queues is set.
    if (submitAdmin(.{
        .opcode = opcode_set_features,
        .cdw10 = feature_number_of_queues,
        .cdw11 = 0,
    }) == null) return 15;
    if (submitAdmin(.{
        .opcode = opcode_create_io_cq,
        .prp1 = @intFromPtr(&io_cq),
        .cdw10 = (@as(u32, queue_depth - 1) << 16) | io_qid,
        .cdw11 = 1,
    }) == null) return 0x100 | last_admin_status;
    if (submitAdmin(.{
        .opcode = opcode_create_io_sq,
        .prp1 = @intFromPtr(&io_sq),
        .cdw10 = (@as(u32, queue_depth - 1) << 16) | io_qid,
        .cdw11 = (@as(u32, io_qid) << 16) | 1,
    }) == null) return 0x200 | last_admin_status;
    return 0;
}

fn initializeConfiguredDevice(acpi_rsdp: u64) u32 {
    const host = pci.Host.openWithRsdp(acpi_rsdp) orelse return 1;
    var failure: u32 = 2;
    var index: usize = 0;
    while (host.findClassAt(0x01, 0x08, index)) |device| : (index += 1) {
        const status = initializeDevice(device);
        if (status == 28) {
            if (failure == 2 or failure == 28) failure = status;
            continue;
        }
        failure = status | (@as(u32, last_admin_status) << 16);
        if (status != 0) continue;
        return 0;
    }
    return failure;
}

fn transfer(write: bool, lba: u64, bytes: []u8) bool {
    if (bytes.len == 0 or bytes.len > page_bytes or bytes.len % namespace_lba_bytes != 0) return false;
    const count: u32 = @intCast(bytes.len / namespace_lba_bytes);
    if (lba > namespace_lbas or count > namespace_lbas - lba) return false;
    const command: Command = .{
        .opcode = if (write) opcode_write else opcode_read,
        .namespace_id = namespace_id,
        .prp1 = @intFromPtr(bytes.ptr),
        .cdw10 = @truncate(lba),
        .cdw11 = @truncate(lba >> 32),
        .cdw12 = count - 1,
    };
    return submitIo(command);
}

fn transferBytes(write: bool, lba512: u64, data: []u8) bool {
    if (data.len == 0 or data.len % 512 != 0) return false;
    const sectors = namespace_lbas * (namespace_lba_bytes / 512);
    if (lba512 >= sectors or data.len / 512 > sectors - lba512 or
        lba512 % (namespace_lba_bytes / 512) != 0 or data.len % namespace_lba_bytes != 0) return false;
    var byte_offset: usize = 0;
    if (!write) last_read_word = 0;
    while (byte_offset < data.len) {
        const amount = @min(page_bytes, data.len - byte_offset);
        if (amount % namespace_lba_bytes != 0) return false;
        const current_lba512 = lba512 + byte_offset / 512;
        const device_lba = current_lba512 * 512 / namespace_lba_bytes;
        if (write) @memcpy(data_buffer[0..amount], data[byte_offset..][0..amount]);
        if (!transfer(write, device_lba, data_buffer[0..amount])) return false;
        if (!write) {
            if (byte_offset == 0 and amount >= 8) last_read_word = std.mem.readInt(u64, data_buffer[0..8], .little);
            @memcpy(data[byte_offset..][0..amount], data_buffer[0..amount]);
        }
        byte_offset += amount;
    }
    return true;
}

/// Destructive check for a disposable QEMU test namespace. Writes one 4 KiB
/// pattern, flushes it, reads it back, and compares every byte.
pub fn probeReadWrite() bool {
    return probeStatus() == 0;
}

pub fn probeStatus() u32 {
    const init_status = initializeConfiguredDevice(0);
    if (init_status != 0) return init_status;
    if (namespace_lbas * namespace_lba_bytes < 16 * 512) return 20;
    for (&data_buffer, 0..) |*byte, index| byte.* = @truncate(index *% 37 +% 11);
    if (!transferBytes(true, 8, &data_buffer)) return 21;
    if (!submitIo(.{ .opcode = opcode_flush, .namespace_id = namespace_id })) return 22;
    @memset(&data_buffer, 0);
    if (!transferBytes(false, 8, &data_buffer)) return 23;
    for (&data_buffer, 0..) |byte, index| {
        if (byte != @as(u8, @truncate(index *% 37 +% 11))) return 24;
    }
    return 0;
}

fn initializeStorage(bus: *storage.StorageBus) bool {
    if (initialized) {
        bus.driver_error = @intCast(init_error);
        bus.driver_failed = init_error != 0;
        bus.driver_ready = init_error == 0;
        return init_error == 0;
    }
    initialized = true;
    init_error = initializeConfiguredDevice(0);
    bus.driver_error = @intCast(init_error);
    bus.driver_ready = init_error == 0;
    bus.driver_failed = init_error != 0;
    return init_error == 0;
}

fn runStorage(bus: *storage.StorageBus) usize {
    if (!initialized and !initializeStorage(bus)) return 0;
    if (init_error != 0) return 0;
    if (bus.request_ready and bus.request_id != bus.completed_id) {
        const lba512 = bus.block_index * (storage.block_size / 512);
        const ok = transferBytes(false, lba512, &bus.data);
        bus.status = @intFromBool(!ok);
        bus.bytes_read = if (ok) storage.block_size else 0;
        bus.completed_id = bus.request_id;
        bus.request_ready = false;
    }
    return 1;
}

fn routerReply(bus: *storage.BuddyBlocksSystemBus, request: ipc.Message, status: u32, value: u64) void {
    _ = ipc.send(&bus.router, .{
        .source = ipc.Program.disk,
        .target = request.source,
        .kind = ipc.Kind.disk_complete,
        .request_id = request.request_id,
        .block_id = request.block_id,
        .status = status,
        .aux = @truncate(value),
        .connection_id = @truncate(value >> 32),
    });
}

fn runRouter(bus: *storage.BuddyBlocksSystemBus) usize {
    if (!initialized) {
        initialized = true;
        init_error = initializeConfiguredDevice(bus.acpi_rsdp);
        if (init_error != 0) {
            bus.error_code = init_error;
            return 0;
        }
        if (!ipc.register(&bus.router, ipc.Program.disk)) {
            bus.error_code = 20;
            return 0;
        }
    }
    const request = ipc.receive(&bus.router, ipc.Program.disk) orelse return 1;
    if (request.kind == ipc.Kind.disk_capacity) {
        const sectors = namespace_lbas * (namespace_lba_bytes / 512);
        routerReply(bus, request, 0, sectors);
        return 1;
    }
    if (request.kind == ipc.Kind.disk_flush) {
        const ok = submitIo(.{ .opcode = opcode_flush, .namespace_id = namespace_id });
        routerReply(bus, request, @intFromBool(!ok), 0);
        return 1;
    }
    if ((request.kind != ipc.Kind.disk_read and request.kind != ipc.Kind.disk_write) or
        request.length == 0 or request.length % 512 != 0)
    {
        routerReply(bus, request, 1, 0);
        return 1;
    }
    const block = ipc.getBlock(&bus.router, request.block_id, ipc.Program.disk, request.offset, request.length) orelse {
        routerReply(bus, request, 1, 0);
        return 1;
    };
    const ok = transferBytes(request.kind == ipc.Kind.disk_write, request.aux, block);
    routerReply(bus, request, @intFromBool(!ok), 0);
    return 1;
}

fn nativeReply(call: *const abi.rutine.Call, message: ipc.Message, status: u32, value: u64) usize {
    const reply: ipc.Message = .{
        .source = ipc.Program.disk,
        .target = message.source,
        .kind = ipc.Kind.disk_complete,
        .request_id = message.request_id,
        .block_id = message.block_id,
        .status = status,
        .aux = @truncate(value),
        .connection_id = @truncate(value >> 32),
    };
    return @intFromBool(call.operations.send(call.token, &reply) == .ok);
}

fn handoffAcpiRsdp() u64 {
    // On x86_64 UEFI boot, Revolution places Handoff at 0x0400_0000 with acpi_rsdp at offset 432.
    const base: usize = 0x0400_0000;
    const magic: *const [8]u8 = @ptrFromInt(base);
    if (!std.mem.eql(u8, magic, "RVBUDDY1")) return 0;
    return @as(*const u64, @ptrFromInt(base + 432)).*;
}

fn handleNative(call: *const abi.rutine.Call) usize {
    if (!call.valid() or call.endpoint != ipc.Program.disk) return 0;
    const message = call.message;
    if (message.flags & ipc.delivery_error != 0) return 1;
    if (!initialized) {
        initialized = true;
        init_error = initializeConfiguredDevice(handoffAcpiRsdp());
    }
    if (init_error != 0) return nativeReply(call, message, init_error, 0);
    if (message.kind == ipc.Kind.disk_capacity) {
        const sectors = namespace_lbas * (namespace_lba_bytes / 512);
        return nativeReply(call, message, 0, sectors);
    }
    if (message.kind == ipc.Kind.disk_flush) {
        const ok = submitIo(.{ .opcode = opcode_flush, .namespace_id = namespace_id });
        return nativeReply(call, message, @intFromBool(!ok), 0);
    }
    if ((message.kind != ipc.Kind.disk_read and message.kind != ipc.Kind.disk_write) or
        message.length == 0 or message.length % 512 != 0)
    {
        return nativeReply(call, message, 1, 0);
    }
    const block = call.operations.block(call.token, &message) orelse return nativeReply(call, message, 1, 0);
    const ok = transferBytes(message.kind == ipc.Kind.disk_write, message.aux, block[0..message.length]);
    return nativeReply(call, message, @intFromBool(!ok), if (message.kind == ipc.Kind.disk_read and ok) last_read_word else 0);
}

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity == @sizeOf(abi.rutine.Call)) return handleNative(@ptrCast(@alignCast(memory)));
    if (capacity >= @sizeOf(storage.BuddyBlocksSystemBus)) {
        return runRouter(@ptrCast(@alignCast(memory)));
    }
    if (capacity >= @sizeOf(storage.StorageBus)) {
        const bus: *storage.StorageBus = @ptrCast(@alignCast(memory));
        if (bus.magic != storage.storage_magic) return 0;
        return runStorage(bus);
    }
    return 0;
}
