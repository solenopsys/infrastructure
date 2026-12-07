const builtin = @import("builtin");
const net = @import("net_abi");
const ipc = @import("ipc_abi");

const x86_64 = builtin.cpu.arch == .x86_64;
const riscv64 = builtin.cpu.arch == .riscv64;
const vm_block_address: usize = if (riscv64) 0x8900_0000 else if (x86_64) 0x0a00_0000 else 0x4c00_0000;
const zbd_block_address: usize = if (riscv64) 0x8a00_0000 else if (x86_64) 0x0b00_0000 else 0x4d00_0000;
const max_vm_image: usize = 16 * 1024 * 1024;

const BlockHeader = extern struct {
    magic: [4]u8,
    version: u16,
    header_size: u16,
    architecture: u16,
    abi: u16,
    image_size: u32,
    memory_size: u32,
    entry_offset: u32,
    flags: u32,
    reserved: u32,
};
const Mcb2Header = extern struct {
    base: BlockHeader,
    relocation_table_offset: u32,
    relocation_count: u32,
    total_size: u32,
    reserved: u32,
};
const ZbdHeader = extern struct {
    magic: [4]u8,
    artifact_length: u32,
    output_capacity: u32,
    output_length: u32,
};
const Entry = *const fn ([*]u8, usize) callconv(.c) usize;

var vm_entry: ?Entry = null;
var pending_reply: ?ipc.Message = null;

fn prepareVm() ?Entry {
    if (vm_entry) |entry| return entry;
    const header: *const BlockHeader = @ptrFromInt(vm_block_address);
    if (!std.mem.eql(u8, &header.magic, "MCB1") or header.version != 2 or header.header_size != 4096 or
        header.architecture != (if (riscv64) 3 else if (x86_64) 2 else 1) or header.abi != 1 or header.flags != 4 or header.image_size == 0 or
        header.memory_size < header.image_size or header.memory_size > max_vm_image or header.entry_offset >= header.image_size) return null;
    const extended: *const Mcb2Header = @ptrFromInt(vm_block_address);
    if (extended.relocation_table_offset != header.header_size + header.memory_size or extended.reserved != 0 or
        extended.total_size != extended.relocation_table_offset + extended.relocation_count * @sizeOf(u32)) return null;
    const image_address = vm_block_address + header.header_size;
    const image: [*]u8 = @ptrFromInt(image_address);
    @memset(image[header.image_size..header.memory_size], 0);
    const relocation_table: [*]const u32 = @ptrFromInt(vm_block_address + extended.relocation_table_offset);
    const delta = @as(i128, @intCast(image_address)) - @as(i128, extended.base.reserved);
    for (relocation_table[0..extended.relocation_count]) |relocation_offset| {
        const offset: usize = relocation_offset;
        if (offset % @alignOf(u64) != 0 or offset > header.image_size or header.image_size - offset < @sizeOf(u64)) return null;
        const slot: *u64 = @ptrCast(@alignCast(image + offset));
        const relocated = @as(i128, slot.*) + delta;
        if (relocated < 0 or relocated > std.math.maxInt(u64)) return null;
        slot.* = @intCast(relocated);
    }
    const entry: Entry = @ptrFromInt(image_address + header.entry_offset);
    vm_entry = entry;
    return entry;
}

fn reply(message: ipc.Message, status: u32, length: u32) void {
    pending_reply = .{ .source = ipc.Program.zrun, .target = message.source, .kind = ipc.Kind.zrun_complete, .connection_id = message.connection_id, .request_id = message.request_id, .block_id = message.block_id, .status = status, .length = length };
}

fn execute(bus: *net.NetworkBus, message: ipc.Message) void {
    const input = ipc.getBlock(&bus.router, message.block_id, ipc.Program.zrun, 0, net.tcp_message_data_size) orelse return;
    const entry = prepareVm() orelse {
        reply(message, 1, 0);
        return;
    };
    const header: *ZbdHeader = @ptrFromInt(zbd_block_address);
    if (!std.mem.eql(u8, &header.magic, "ZBD1")) {
        reply(message, 1, 0);
        return;
    }
    const total_size = @sizeOf(ZbdHeader) + @as(usize, header.artifact_length) + header.output_capacity;
    if (total_size > 16 * 1024 * 1024) {
        reply(message, 1, 0);
        return;
    }
    header.output_length = 0;
    const result = entry(@ptrFromInt(zbd_block_address), total_size);
    if (result != 0 or header.output_length > header.output_capacity or header.output_length > input.len) {
        reply(message, @intCast(if (result == 0) 2 else result), 0);
        return;
    }
    const output: [*]const u8 = @ptrFromInt(zbd_block_address + @sizeOf(ZbdHeader) + header.artifact_length);
    @memcpy(input[0..header.output_length], output[0..header.output_length]);
    reply(message, 0, header.output_length);
}

/// zRun handler: runs the precompiled JS bytecode from a ZBD data block and
/// returns the script output in the same transferred request block.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(net.NetworkBus)) return 0;
    const bus: *net.NetworkBus = @ptrCast(@alignCast(memory));
    if (!ipc.register(&bus.router, ipc.Program.zrun)) return 0;
    for (0..ipc.queue_capacity) |_| {
        if (pending_reply) |response| {
            if (!ipc.send(&bus.router, response)) return 0;
            pending_reply = null;
        }
        const message = ipc.receive(&bus.router, ipc.Program.zrun) orelse break;
        if (message.flags & ipc.delivery_error != 0) continue;
        if (message.kind == ipc.Kind.zrun_execute) execute(bus, message) else if (message.kind == ipc.Kind.tcp_send_complete) {
            pending_reply = .{ .source = ipc.Program.zrun, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_recycle, .connection_id = message.connection_id, .request_id = message.request_id, .block_id = message.block_id };
        }
    }
    return 0;
}

const std = @import("std");
