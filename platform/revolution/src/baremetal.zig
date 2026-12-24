const domain_check = @import("diagnostics/domain_check.zig");
const isolation_check = @import("diagnostics/isolation_check.zig");
const std = @import("std");
const builtin = @import("builtin");
const hal = @import("hal");
const abi = @import("revolution-abi");
const crypto_driver = @import("rutineset").security.driver;
pub const crypto_acceleration = @import("crypto_options").accelerated;
pub const revolutionBlockHash = crypto_driver.hash;

pub fn cryptoFeatures() crypto_driver.Features {
    if (!crypto_acceleration) return .{};
    return hal.cryptoFeatures(crypto_driver.Features);
}
comptime {
    abi.hal.check(hal);
}
const boot_rutines = @import("boot_rutines");
const disk_boot = @import("disk_boot_abi.zig");
const pci_probe_options = @import("pci_probe_options");
pub export var multiboot_info_address: usize = 0;
const Disk = @import("disk-client").Disk;
const SectorDevice = abi.storage.SectorDevice;
const Message = @import("core/message.zig").Message;
const MessageStatus = @import("core/message.zig").Status;
const Ring = @import("core/ring.zig").Ring;
const Registry = @import("core/region.zig").Registry;
const Core = @import("core/microcore.zig").Core;
const storage = @import("storage_abi");
const sql_abi = @import("sql_abi");
const sql_runtime = @import("sql_runtime");
const sql_engine_abi = @import("sql_engine_abi");

const Queue = Ring(64);
const x86_64 = builtin.cpu.arch == .x86_64;
const riscv64 = builtin.cpu.arch == .riscv64;
const hw_block_addresses = if (riscv64) [_]usize{ 0x8200_0000, 0x8300_0000 } else if (x86_64) [_]usize{ 0x0200_0000, 0x0300_0000 } else [_]usize{ 0x4100_0000, 0x4200_0000 };
const driver_block_address: usize = if (riscv64) 0x8400_0000 else if (x86_64) 0x0400_0000 else 0x4300_0000;
const pingpong_block_address: usize = if (riscv64) 0x8500_0000 else if (x86_64) 0x0500_0000 else 0x4400_0000;
const tcp_stack_block_address: usize = if (riscv64) 0x8600_0000 else if (x86_64) 0x0600_0000 else 0x4500_0000;
const http_server_block_address: usize = if (riscv64) 0x8700_0000 else if (x86_64) 0x0700_0000 else 0x4600_0000;
const message_router_block_address: usize = if (riscv64) 0x8780_0000 else if (x86_64) 0x0800_0000 else 0x4700_0000;
const buddy_memory_block_address: usize = if (riscv64) 0x8600_0000 else if (x86_64) 0x0600_0000 else 0x4500_0000;
const buddy_store_block_address: usize = if (riscv64) 0x8780_0000 else if (x86_64) 0x0800_0000 else 0x4700_0000;
const storage_router_block_address: usize = if (riscv64) 0x8800_0000 else if (x86_64) 0x0900_0000 else 0x4800_0000;
const zrun_handler_block_address: usize = if (riscv64) 0x8800_0000 else if (x86_64) 0x0900_0000 else 0x4800_0000;
const zrun_vm_block_address: usize = if (riscv64) 0x8600_0000 else if (x86_64) 0x0600_0000 else 0x4500_0000;
const zrun_vm_second_block_address: usize = if (riscv64) 0x8780_0000 else if (x86_64) 0x0800_0000 else 0x4700_0000;
const relocation_probe_block_address: usize = if (riscv64) 0x8500_0000 else if (x86_64) 0x0500_0000 else 0x4400_0000;
const sql_frontend_block_address: usize = if (riscv64) 0x8900_0000 else if (x86_64) 0x0a00_0000 else 0x4900_0000;
const sql_pages_block_address: usize = if (riscv64) 0x8a00_0000 else if (x86_64) 0x0b00_0000 else 0x4a00_0000;
const sql_engine_block_address: usize = if (riscv64) 0x8b00_0000 else if (x86_64) 0x0c00_0000 else 0x4b00_0000;
const zrun_data_block_address: usize = if (riscv64) 0x8700_0000 else if (x86_64) 0x0700_0000 else 0x4600_0000;
const hw_program_memory_size: usize = 64;
const max_block_image_size: usize = 16 * 1024 * 1024;
const max_block_relocations: usize = max_block_image_size / 8;
const max_zrun_data_size: usize = 16 * 1024 * 1024;
const net = @import("net_abi");
const NetworkBus = net.NetworkBus;
pub const std_options: std.Options = .{ .logFn = guestLog };
pub const panic = std.debug.FullPanic(guestPanic);

fn guestPanic(message: []const u8, _: ?usize) noreturn {
    hal.print("[microcore] panic: ");
    hal.print(message);
    hal.print("\r\n");
    hal.systemOff();
}

fn guestLog(comptime level: std.log.Level, comptime _: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    if (level != .err and level != .warn) return;
    var buffer: [256]u8 = undefined;
    hal.print(std.fmt.bufPrint(&buffer, format ++ "\r\n", args) catch return);
}
const ipc = @import("ipc_abi");
var network_bus: NetworkBus = .{};
var router_probe_bytes = [9]u8{ 'Z', 'E', 'R', 'O', ' ', 'C', 'O', 'P', 'Y' };
var storage_bus: storage.StorageBus align(16) = .{};
const ProgramEntry = abi.rutine.LegacyEntry;

fn verifyRouter(router: ProgramEntry) bool {
    const source_id: ipc.ProgramId = 0xfffe;
    const target_id: ipc.ProgramId = 0xfffd;
    const block_id: ipc.BlockId = 0xffff_fffe;
    if (!ipc.register(&network_bus.router, source_id) or !ipc.register(&network_bus.router, target_id)) return false;
    if (!ipc.registerBlock(&network_bus.router, block_id, source_id, &router_probe_bytes, router_probe_bytes.len)) return false;
    if (!ipc.send(&network_bus.router, .{ .source = source_id, .target = target_id, .kind = 1, .request_id = 1, .block_id = block_id, .length = router_probe_bytes.len })) return false;
    _ = router(@ptrCast(&network_bus.router), @sizeOf(@TypeOf(network_bus.router)));
    const delivered = ipc.receive(&network_bus.router, target_id) orelse return false;
    const bytes = ipc.getBlock(&network_bus.router, delivered.block_id, target_id, delivered.offset, delivered.length) orelse return false;
    return delivered.target == target_id and delivered.status == 0 and
        @intFromPtr(bytes.ptr) == @intFromPtr(&router_probe_bytes) and
        eqlBytes(bytes, "ZERO COPY") and network_bus.router.delivered == 1;
}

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

const RelocatableBlockHeader = extern struct {
    base: BlockHeader,
    relocation_table_offset: u32,
    relocation_count: u32,
    total_size: u32,
    reserved: u32,
};
const ZrunDataHeader = extern struct {
    magic: [4]u8,
    artifact_length: u32,
    output_capacity: u32,
    output_length: u32,
};
const emptyQueue = Queue.init();
var requests: [4]Queue = @splat(emptyQueue);
var replies: [4]Queue = @splat(emptyQueue);
var regions: [4]Registry = @splat(.{});
var checksum_bytes = [_]u8{ 1, 2, 3, 4 };
var copy_source = [_]u8{ 9, 8, 7, 6 };
var copy_destination = [_]u8{ 0, 0, 0, 0 };
var demo_regions_ready = true;

fn setupDemoRegions() void {
    regions[1].register(.{ .id = 1, .owner = 1, .bytes = &checksum_bytes, .writable = false }) catch {
        demo_regions_ready = false;
    };
    regions[1].register(.{ .id = 2, .owner = 1, .bytes = &copy_source, .writable = false }) catch {
        demo_regions_ready = false;
    };
    regions[1].register(.{ .id = 3, .owner = 1, .bytes = &copy_destination, .readable = false }) catch {
        demo_regions_ready = false;
    };
}

fn makeLocalCore(core_id: u16) Core {
    var outbound: [4]*Queue = undefined;
    outbound[0] = &replies[0];
    outbound[1] = &replies[1];
    outbound[2] = &replies[2];
    outbound[3] = &replies[3];
    return Core.init(core_id, &requests[core_id], &replies[core_id], outbound, &regions[core_id]);
}

fn printCoreLine(prefix: []const u8, core_id: u64, suffix: []const u8) void {
    var line: [96]u8 = undefined;
    var length: usize = 0;
    for (prefix) |byte| {
        line[length] = byte;
        length += 1;
    }
    var digits: [20]u8 = undefined;
    var digit_count: usize = 0;
    var value = core_id;
    if (value == 0) {
        digits[0] = '0';
        digit_count = 1;
    } else while (value > 0) : (value /= 10) {
        digits[digit_count] = @intCast('0' + value % 10);
        digit_count += 1;
    }
    while (digit_count > 0) {
        digit_count -= 1;
        line[length] = digits[digit_count];
        length += 1;
    }
    for (suffix) |byte| {
        line[length] = byte;
        length += 1;
    }
    hal.print(line[0..length]);
}

fn printHexMask(prefix: []const u8, mask: u32, suffix: []const u8) void {
    const hex = "0123456789abcdef";
    var line: [96]u8 = undefined;
    var length: usize = 0;
    for (prefix) |byte| {
        line[length] = byte;
        length += 1;
    }
    line[length] = hex[@intCast((mask >> 4) & 0xf)];
    length += 1;
    line[length] = hex[@intCast(mask & 0xf)];
    length += 1;
    for (suffix) |byte| {
        line[length] = byte;
        length += 1;
    }
    hal.print(line[0..length]);
}

fn readCounter() u64 {
    return hal.readCounter();
}

fn readCounterFrequency() u64 {
    return hal.readCounterFrequency();
}

fn printNumber(prefix: []const u8, number: u64, suffix: []const u8) void {
    var line: [96]u8 = undefined;
    var length: usize = 0;
    for (prefix) |byte| {
        line[length] = byte;
        length += 1;
    }
    var digits: [20]u8 = undefined;
    var digit_count: usize = 0;
    var value = number;
    if (value == 0) {
        digits[0] = '0';
        digit_count = 1;
    } else while (value > 0) : (value /= 10) {
        digits[digit_count] = @intCast('0' + value % 10);
        digit_count += 1;
    }
    while (digit_count > 0) {
        digit_count -= 1;
        line[length] = digits[digit_count];
        length += 1;
    }
    for (suffix) |byte| {
        line[length] = byte;
        length += 1;
    }
    hal.print(line[0..length]);
}

/// Validate and invoke one MCB1 image with a private working-memory block.
fn loadBlock(block_address: usize) ?ProgramEntry {
    return loadBlockSized(block_address, null);
}

fn loadBlockSized(block_address: usize, image_length: ?usize) ?ProgramEntry {
    if (image_length) |length| if (length < @sizeOf(BlockHeader)) return null;
    const header: *const BlockHeader = @ptrFromInt(block_address);
    if (!eqlBytes(&header.magic, "MCB1") or
        header.architecture != (if (x86_64) 2 else if (riscv64) 3 else 1) or
        header.abi != 1 or
        header.image_size == 0 or
        header.memory_size < header.image_size or
        header.memory_size > max_block_image_size or
        header.entry_offset >= header.image_size) return null;

    if (header.version == 1) {
        if ((header.header_size != @sizeOf(BlockHeader) and header.header_size != 4096) or
            (header.flags != 1 and header.flags != 2) or
            (header.flags == 1 and header.reserved != 0) or
            (header.flags == 2 and header.reserved != block_address + header.header_size)) return null;
    } else if (header.version == 2) {
        if (image_length) |length| if (length < @sizeOf(RelocatableBlockHeader)) return null;
        const extended: *const RelocatableBlockHeader = @ptrFromInt(block_address);
        if (block_address % 4096 != 0 or
            header.header_size != 4096 or
            header.flags != 4 or
            extended.reserved != 0 or
            extended.relocation_count > max_block_relocations or
            extended.relocation_table_offset != header.header_size + header.memory_size or
            extended.total_size != extended.relocation_table_offset + extended.relocation_count * @sizeOf(u32)) return null;
        if (image_length) |length| if (extended.total_size != length) return null;
    } else return null;
    if (image_length) |length| if (@as(usize, header.header_size) + header.image_size > length) return null;

    const image_address = block_address + header.header_size;
    const image: [*]u8 = @ptrFromInt(image_address);
    @memset(image[header.image_size..header.memory_size], 0);

    if (header.version == 2) {
        const extended: *const RelocatableBlockHeader = @ptrFromInt(block_address);
        const relocation_table: [*]const u32 = @ptrFromInt(block_address + extended.relocation_table_offset);
        const delta = @as(i128, @intCast(image_address)) - @as(i128, extended.base.reserved);
        for (relocation_table[0..extended.relocation_count]) |relocation_offset| {
            const offset: usize = relocation_offset;
            if (offset % @alignOf(u64) != 0 or offset > header.image_size or header.image_size - offset < @sizeOf(u64)) return null;
            const slot: *u64 = @ptrCast(@alignCast(image + offset));
            const relocated = @as(i128, slot.*) + delta;
            if (relocated < 0 or relocated > std.math.maxInt(u64)) return null;
            slot.* = @intCast(relocated);
        }
    }
    return @ptrFromInt(image_address + header.entry_offset);
}

fn ownerReport(bytes: [*]const u8, len: usize) callconv(.c) void {
    hal.print(bytes[0..len]);
}

fn runDiskOwner(handoff: *const disk_boot.Handoff, context: *disk_boot.OwnerContext, execution_delegated: bool) bool {
    if (handoff.count < 2 or handoff.count > handoff.images.len) return false;
    const root = handoff.images[0];
    const owner = loadBlockSized(root.address, root.size) orelse return false;
    context.count = handoff.count - 1;
    context.cpu_count = hal.core_count;
    context.execution_delegated = execution_delegated;
    context.report = ownerReport;
    for (handoff.images[1..handoff.count], 0..) |image, index| {
        context.routines[index] = .{
            .entry = loadBlockSized(image.address, image.size) orelse return false,
            .member = image.member,
            .set_id = image.set_id,
        };
    }
    const written = owner(@ptrCast(context), @sizeOf(disk_boot.OwnerContext));
    if (written == 0 or written > context.output.len) return false;
    hal.print(context.output[0..written]);
    return true;
}

fn openBootDisk(handoff: *const disk_boot.Handoff, disk: *Disk) !SectorDevice {
    const driver = loadBlockSized(handoff.disk_driver.address, handoff.disk_driver.size) orelse
        return error.MissingDiskDriver;
    disk.* = .{ .driver = driver, .base = @as(u64, handoff.scratch_lba) * 512 };
    disk.bus.acpi_rsdp = handoff.acpi_rsdp;
    disk.initialize() catch |err| {
        printNumber("[microcore] storage driver initialization error=", disk.bus.error_code, "\r\n");
        return err;
    };
    return disk.device();
}

fn runDiskBoot(handoff: *disk_boot.Handoff) !void {
    const network = if (@hasDecl(boot_rutines, "network_app") and boot_rutines.network_app.enabled)
        handoff.network_driver.address != 0 and boot_rutines.network_app.accepts(&handoff.application_config)
    else
        false;
    const image_check = @hasDecl(boot_rutines, "verifyBootImages") and handoff.network_driver.address == 0;
    var context: disk_boot.OwnerContext = undefined;
    if (!runDiskOwner(handoff, &context, network or image_check or handoff.options.probe_buddy)) return error.OwnerBootFailed;
    if (handoff.options.probe_buddy) {
        const driver = loadBlockSized(handoff.disk_driver.address, handoff.disk_driver.size) orelse return error.DiskDriver;
        if (handoff.application_heap.address == 0) return error.MissingBuddyHeap;
        const heap: [*]u8 = @ptrFromInt(handoff.application_heap.address);
        const result = try @import("diagnostics/buddy_boot_check.zig").check(.{
            .entry = driver,
            .member = .{ .endpoint = abi.ipc.Program.disk, .flags = .{ .autostart = true } },
        }, handoff.scratch_lba, heap[0..handoff.application_heap.size]);
        hal.print(result);
        return;
    }
    var disk: Disk = undefined;
    const needs_disk = if (@hasDecl(boot_rutines, "network_app") and boot_rutines.network_app.enabled)
        network and boot_rutines.network_app.needs_disk
    else
        false;
    if (handoff.options.probe_storage) {
        const device = try openBootDisk(handoff, &disk);
        hal.print(try @import("diagnostics/boot_storage_check.zig").check(device));
    }
    var storage_owner: @import("owner_storage.zig").Storage = undefined;
    var network_heap: ?[]u8 = null;
    const device = if (needs_disk) blk: {
        const driver = loadBlockSized(handoff.disk_driver.address, handoff.disk_driver.size) orelse return error.DiskDriver;
        const storage_bytes = 8 * 1024 * 1024;
        if (handoff.application_heap.address == 0 or handoff.application_heap.size <= storage_bytes)
            return error.MissingBuddyHeap;
        const heap: [*]u8 = @ptrFromInt(handoff.application_heap.address);
        const layout = if (@hasDecl(boot_rutines, "network_app") and
            @hasDecl(boot_rutines.network_app, "block_layout")) boot_rutines.network_app.block_layout else unreachable;
        try storage_owner.init(.{
            .entry = driver,
            .member = .{ .endpoint = abi.ipc.Program.disk, .flags = .{ .autostart = true } },
        }, handoff.scratch_lba, layout, heap[0..storage_bytes]);
        network_heap = heap[storage_bytes..handoff.application_heap.size];
        break :blk storage_owner.device();
    } else null;
    const images = context.routines[0..context.count];
    if (@hasDecl(boot_rutines, "verifyBootImages")) {
        if (image_check) {
            try boot_rutines.verifyBootImages(hal.core_count, images);
            hal.print("[microcore] RUTINESET IMAGE CHECK PASS\r\n");
        }
    }
    printNumber("[microcore] BUDDY DISK BOOT PASS routines=", images.len, "\r\n");
    if (@hasDecl(boot_rutines, "network_app") and boot_rutines.network_app.enabled) {
        if (network) runNetworkApplication(&handoff.application_config, handoff, images, device, if (needs_disk) storage_owner.blocks() else null, network_heap);
    }
}

fn runHwBlock(block_address: usize) bool {
    const entry = loadBlock(block_address) orelse return false;
    var memory: [hw_program_memory_size]u8 = @splat(0);
    const output_length = entry(&memory, memory.len);
    if (output_length == 0 or output_length > memory.len) return false;
    hal.print(memory[0..output_length]);
    return true;
}

fn runZrunBlock(block_address: usize) bool {
    const entry = loadBlock(block_address) orelse return false;
    const header: *ZrunDataHeader = @ptrFromInt(zrun_data_block_address);
    if (!eqlBytes(&header.magic, "ZBD1")) return false;
    const total_size = @sizeOf(ZrunDataHeader) + @as(usize, header.artifact_length) + header.output_capacity;
    if (total_size > max_zrun_data_size) return false;

    const result = entry(@ptrFromInt(zrun_data_block_address), total_size);
    if (result != 0 or header.output_length > header.output_capacity) {
        printNumber("[microcore] ZRUN ERROR=", result, "\r\n");
        return false;
    }

    const output: [*]const u8 = @ptrFromInt(zrun_data_block_address + @sizeOf(ZrunDataHeader) + header.artifact_length);
    const output_bytes = output[0..header.output_length];
    if (!eqlBytes(output_bytes, "Hello from zRun HTTP backend!\n42\n")) return false;
    if (block_address == zrun_vm_block_address) {
        const runs: u64 = 10_000;
        const start = readCounter();
        for (0..runs) |_| {
            header.output_length = 0;
            if (entry(@ptrFromInt(zrun_data_block_address), total_size) != 0 or header.output_length > header.output_capacity) return false;
        }
        const elapsed = readCounter() -% start;
        if (elapsed == 0) return false;
        printNumber("[microcore] ZRUN VM RUNS=10000 PER_SEC=", runs * readCounterFrequency() / elapsed, "\r\n");
    }
    hal.print("[microcore] ZRUN OUTPUT: ");
    hal.print(output_bytes);
    hal.print("[microcore] ZRUN BYTECODE PASS\r\n");
    return true;
}

fn runRelocationProbe() bool {
    const entry = loadBlock(relocation_probe_block_address) orelse return false;
    var memory: [64]u8 = @splat(0);
    const length = entry(&memory, memory.len);
    if (length > memory.len) return false;
    return eqlBytes(memory[0..length], "MCB2 RELOC PASS");
}

fn runSqlFrontendBlock() noreturn {
    const frontend = loadBlock(sql_frontend_block_address) orelse {
        hal.print("[microcore] SQL FRONTEND MCB LOAD FAIL\r\n");
        hal.systemOff();
    };
    var bus: sql_runtime.Bus align(16) = .{};
    var request_block: [512]u8 align(16) = @splat(0);
    if (!ipc.register(&bus.router, ipc.Program.sql_client) or
        !ipc.registerBlock(&bus.router, 1, ipc.Program.sql_client, &request_block, request_block.len))
    {
        hal.print("[microcore] SQL IPC REGISTER FAIL\r\n");
        hal.systemOff();
    }

    const request: *align(1) sql_abi.TokenizeRequest = @ptrCast(&request_block);
    request.* = .{
        .magic = sql_abi.tokenize_magic,
        .sql_offset = 32,
        .sql_length = 10,
        .token_offset = 64,
        .token_capacity = 32,
    };
    @memcpy(request_block[32..42], "select 42;");

    // One cooperative call registers the service; requests and replies then
    // move only through the router and its registered RAM block table.
    _ = frontend(@ptrCast(&bus), @sizeOf(sql_runtime.Bus));
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.sql_frontend,
        .kind = ipc.Kind.sql_frontend_parse,
        .request_id = 0x51,
        .block_id = 1,
        .length = request_block.len,
    })) {
        hal.print("[microcore] SQL IPC SUBMIT FAIL\r\n");
        hal.systemOff();
    }
    const router = loadBlock(storage_router_block_address) orelse {
        hal.print("[microcore] SQL ROUTER MCB LOAD FAIL\r\n");
        hal.systemOff();
    };
    _ = router(@ptrCast(&bus.router), @sizeOf(@TypeOf(bus.router)));
    _ = frontend(@ptrCast(&bus), @sizeOf(sql_runtime.Bus));
    _ = router(@ptrCast(&bus.router), @sizeOf(@TypeOf(bus.router)));

    const completion = ipc.receive(&bus.router, ipc.Program.sql_client) orelse {
        hal.print("[microcore] SQL IPC COMPLETION MISSING\r\n");
        hal.systemOff();
    };
    const returned = ipc.getBlock(&bus.router, completion.block_id, ipc.Program.sql_client, completion.offset, completion.length) orelse {
        hal.print("[microcore] SQL IPC BLOCK RETURN FAIL\r\n");
        hal.systemOff();
    };
    const result: *align(1) const sql_abi.TokenizeRequest = @ptrCast(returned.ptr);
    if (completion.kind != ipc.Kind.sql_frontend_complete or completion.request_id != 0x51 or
        completion.status != @backingInt(sql_abi.Status.ok) or result.token_count != 4 or
        bus.router.blocks[0].owner != ipc.Program.sql_client)
    {
        hal.print("[microcore] SQL IPC RESULT FAIL\r\n");
        hal.systemOff();
    }
    printNumber("[microcore] SQL IPC MCB PASS tokens=", result.token_count, "\r\n");
    hal.systemOff();
}

fn tickSqlPages(driver: ProgramEntry, allocator: ProgramEntry, pages: ProgramEntry, router: ProgramEntry, bus: *storage.BuddyBlocksSystemBus) void {
    const memory: [*]u8 = @ptrCast(bus);
    _ = driver(memory, @sizeOf(storage.BuddyBlocksSystemBus));
    _ = allocator(memory, @sizeOf(storage.BuddyBlocksSystemBus));
    _ = pages(memory, @sizeOf(storage.BuddyBlocksSystemBus));
    _ = router(@ptrCast(&bus.router), @sizeOf(@TypeOf(bus.router)));
}

fn sqlBlockOwnedBy(bus: *const storage.BuddyBlocksSystemBus, block_id: ipc.BlockId, owner: ipc.ProgramId) bool {
    for (bus.router.blocks) |block| {
        if (block.registered and block.id == block_id) return block.owner == owner;
    }
    return false;
}

const SqlGraphPage = struct {
    block_id: ipc.BlockId,
    lease_id: u64,
    bytes: []u8,
};

fn acquireSqlGraphPage(
    driver: ProgramEntry,
    allocator: ProgramEntry,
    pages: ProgramEntry,
    router: ProgramEntry,
    bus: *storage.BuddyBlocksSystemBus,
    command_block: []u8,
    page_number: u64,
    request_id: u32,
) ?SqlGraphPage {
    const command: *align(1) sql_abi.PageCommand = @ptrCast(command_block.ptr);
    command.* = .{ .page_number = page_number };
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.sql_pages,
        .kind = ipc.Kind.sql_pages_acquire,
        .request_id = request_id,
        .block_id = 0x51,
        .length = @sizeOf(sql_abi.PageCommand),
    })) return null;

    var control_returned = false;
    var page_block: ipc.BlockId = 0;
    for (0..1_000_000) |_| {
        tickSqlPages(driver, allocator, pages, router, bus);
        while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
            if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != request_id) continue;
            if (message.flags & sql_abi.page_data_flag != 0) {
                page_block = message.block_id;
            } else {
                const returned = ipc.getBlock(&bus.router, message.block_id, ipc.Program.sql_client, message.offset, message.length) orelse return null;
                const result: *align(1) const sql_abi.PageCommand = @ptrCast(returned.ptr);
                if (message.status != 0 or result.status != 0 or result.page_number != page_number) return null;
                command.* = result.*;
                control_returned = true;
            }
        }
        if (control_returned and page_block != 0) {
            const bytes = ipc.getBlock(&bus.router, page_block, ipc.Program.sql_client, 0, sql_abi.page_size) orelse return null;
            return .{ .block_id = page_block, .lease_id = command.lease_id, .bytes = bytes };
        }
        hal.cpuRelax();
    }
    return null;
}

fn releaseSqlGraphPage(
    pages: ProgramEntry,
    router: ProgramEntry,
    bus: *storage.BuddyBlocksSystemBus,
    page: SqlGraphPage,
    request_id: u32,
) bool {
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.sql_pages,
        .kind = ipc.Kind.sql_pages_release,
        .request_id = request_id,
        .block_id = page.block_id,
        .length = sql_abi.page_size,
        .connection_id = @truncate(page.lease_id >> 32),
        .aux = @truncate(page.lease_id),
    })) return false;
    _ = router(@ptrCast(&bus.router), @sizeOf(@TypeOf(bus.router)));
    _ = pages(@ptrCast(bus), @sizeOf(storage.BuddyBlocksSystemBus));
    return sqlBlockOwnedBy(bus, page.block_id, ipc.Program.sql_pages);
}

fn markSqlGraphPageDirty(
    driver: ProgramEntry,
    allocator: ProgramEntry,
    pages: ProgramEntry,
    router: ProgramEntry,
    bus: *storage.BuddyBlocksSystemBus,
    page: SqlGraphPage,
    request_id: u32,
) bool {
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.sql_pages,
        .kind = ipc.Kind.sql_pages_mark_dirty,
        .request_id = request_id,
        .block_id = page.block_id,
        .length = sql_abi.page_size,
        .connection_id = @truncate(page.lease_id >> 32),
        .aux = @truncate(page.lease_id),
    })) return false;
    for (0..1_000_000) |_| {
        tickSqlPages(driver, allocator, pages, router, bus);
        while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
            if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != request_id) continue;
            return message.status == 0 and message.block_id == page.block_id;
        }
        hal.cpuRelax();
    }
    return false;
}

fn flushSqlGraphPages(
    driver: ProgramEntry,
    allocator: ProgramEntry,
    pages: ProgramEntry,
    router: ProgramEntry,
    bus: *storage.BuddyBlocksSystemBus,
    command_block: []u8,
    request_id: u32,
) bool {
    const command: *align(1) sql_abi.PageCommand = @ptrCast(command_block.ptr);
    command.* = .{};
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.sql_pages,
        .kind = ipc.Kind.sql_pages_flush,
        .request_id = request_id,
        .block_id = 0x51,
        .length = @sizeOf(sql_abi.PageCommand),
    })) return false;
    for (0..1_000_000) |_| {
        tickSqlPages(driver, allocator, pages, router, bus);
        while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
            if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != request_id) continue;
            return message.status == @backingInt(sql_abi.Status.ok);
        }
        hal.cpuRelax();
    }
    return false;
}

fn verifySqlEngineViaBlocks(
    engine: ProgramEntry,
    driver: ProgramEntry,
    allocator: ProgramEntry,
    pages: ProgramEntry,
    router: ProgramEntry,
    bus: *storage.BuddyBlocksSystemBus,
    command_block: []u8,
    disk_buffer: ipc.BlockId,
) bool {
    var request: sql_engine_abi.Request align(16) = .{ .mode = 1 };
    if (engine(@ptrCast(&request), @sizeOf(@TypeOf(request))) == 0 or
        request.status != 1 or request.error_code != 0 or request.row_count != 2 or
        request.image_size != 2 * sql_abi.page_size or !eqlBytes(request.image[0..15], "SQLite format 3"))
        return false;
    for (0..2) |page_index| {
        const page_number: u64 = 32 + page_index;
        const page = acquireSqlGraphPage(driver, allocator, pages, router, bus, command_block, page_number, @intCast(0x5401 + page_index * 4)) orelse return false;
        const start = page_index * sql_abi.page_size;
        @memcpy(page.bytes, request.image[start .. start + sql_abi.page_size]);
        if (!markSqlGraphPageDirty(driver, allocator, pages, router, bus, page, @intCast(0x5402 + page_index * 4))) return false;
        if (!releaseSqlGraphPage(pages, router, bus, page, @intCast(0x5403 + page_index * 4))) return false;
    }
    if (!flushSqlGraphPages(driver, allocator, pages, router, bus, command_block, 0x5410)) return false;
    for (0..2) |page_index| {
        const page_number: u64 = 32 + page_index;
        const request_id: u32 = @intCast(0x5411 + page_index);
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.disk,
            .kind = ipc.Kind.disk_read,
            .request_id = request_id,
            .block_id = disk_buffer,
            .length = sql_abi.page_size,
            .aux = @intCast(page_number * (sql_abi.page_size / 512)),
        })) return false;
        var read_done = false;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind != ipc.Kind.disk_complete or message.request_id != request_id) continue;
                if (message.status != 0 or message.block_id != disk_buffer) return false;
                read_done = true;
            }
            if (read_done) break;
            hal.cpuRelax();
        }
        if (!read_done) return false;
        const page_bytes = ipc.getBlock(&bus.router, disk_buffer, ipc.Program.sql_client, 0, sql_abi.page_size) orelse return false;
        const start = page_index * sql_abi.page_size;
        if (!eqlBytes(page_bytes[0..15], if (page_index == 0) "SQLite format 3" else request.image[sql_abi.page_size .. sql_abi.page_size + 15])) return false;
        @memcpy(request.image[start .. start + sql_abi.page_size], page_bytes);
    }

    request.mode = 2;
    if (engine(@ptrCast(&request), @sizeOf(@TypeOf(request))) == 0 or
        request.status != 2 or request.error_code != 0 or request.row_count != 2)
        return false;
    return true;
}

fn readSqlGraphU32(page: []const u8, offset: usize) u32 {
    return @as(u32, page[offset]) |
        (@as(u32, page[offset + 1]) << 8) |
        (@as(u32, page[offset + 2]) << 16) |
        (@as(u32, page[offset + 3]) << 24);
}

/// Read a tiny relational page graph through sql-pages: root → catalog → table
/// → row and index pages. This exercises database-style page references rather
/// than treating the device as one opaque byte buffer.
fn verifySqlBlockGraph(
    driver: ProgramEntry,
    allocator: ProgramEntry,
    pages: ProgramEntry,
    router: ProgramEntry,
    bus: *storage.BuddyBlocksSystemBus,
    command_block: []u8,
    verify_block: ipc.BlockId,
) bool {
    const root = acquireSqlGraphPage(driver, allocator, pages, router, bus, command_block, 10, 0x5301) orelse return false;
    const root_ok = eqlBytes(root.bytes[0..4], "MGR1") and readSqlGraphU32(root.bytes, 4) == 1 and readSqlGraphU32(root.bytes, 8) == 11;
    if (!releaseSqlGraphPage(pages, router, bus, root, 0x5302) or !root_ok) return false;

    const catalog = acquireSqlGraphPage(driver, allocator, pages, router, bus, command_block, 11, 0x5303) orelse return false;
    const catalog_ok = eqlBytes(catalog.bytes[0..4], "CAT1") and
        readSqlGraphU32(catalog.bytes, 4) == 1 and
        readSqlGraphU32(catalog.bytes, 8) == 12 and
        readSqlGraphU32(catalog.bytes, 12) == 13 and
        readSqlGraphU32(catalog.bytes, 16) == 5 and
        eqlBytes(catalog.bytes[20..25], "items");
    if (!releaseSqlGraphPage(pages, router, bus, catalog, 0x5304) or !catalog_ok) return false;

    const rows = acquireSqlGraphPage(driver, allocator, pages, router, bus, command_block, 12, 0x5305) orelse return false;
    const rows_ok = eqlBytes(rows.bytes[0..4], "TAB1") and
        readSqlGraphU32(rows.bytes, 4) == 2 and
        readSqlGraphU32(rows.bytes, 8) == 1 and readSqlGraphU32(rows.bytes, 12) == 42 and
        readSqlGraphU32(rows.bytes, 16) == 2 and readSqlGraphU32(rows.bytes, 20) == 99;
    if (!rows_ok) return false;
    rows.bytes[12] = 43;
    if (!markSqlGraphPageDirty(driver, allocator, pages, router, bus, rows, 0x5306) or
        !releaseSqlGraphPage(pages, router, bus, rows, 0x5309) or
        !flushSqlGraphPages(driver, allocator, pages, router, bus, command_block, 0x5310)) return false;

    const index = acquireSqlGraphPage(driver, allocator, pages, router, bus, command_block, 13, 0x5307) orelse return false;
    const index_ok = eqlBytes(index.bytes[0..4], "IDX1") and
        readSqlGraphU32(index.bytes, 4) == 2 and
        readSqlGraphU32(index.bytes, 8) == 1 and readSqlGraphU32(index.bytes, 12) == 0 and
        readSqlGraphU32(index.bytes, 16) == 2 and readSqlGraphU32(index.bytes, 20) == 1;
    if (!releaseSqlGraphPage(pages, router, bus, index, 0x5308) or !index_ok) return false;

    const persisted_rows = acquireSqlGraphPage(driver, allocator, pages, router, bus, command_block, 12, 0x5311) orelse return false;
    const persisted_ok = eqlBytes(persisted_rows.bytes[0..4], "TAB1") and
        readSqlGraphU32(persisted_rows.bytes, 4) == 2 and
        readSqlGraphU32(persisted_rows.bytes, 8) == 1 and readSqlGraphU32(persisted_rows.bytes, 12) == 43 and
        readSqlGraphU32(persisted_rows.bytes, 16) == 2 and readSqlGraphU32(persisted_rows.bytes, 20) == 99;
    if (!releaseSqlGraphPage(pages, router, bus, persisted_rows, 0x5312) or !persisted_ok) return false;

    // Read the changed table page directly from virtio-blk after page-cache
    // flush, so this verifies persistence rather than a cache hit.
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.disk,
        .kind = ipc.Kind.disk_read,
        .request_id = 0x5313,
        .block_id = verify_block,
        .length = sql_abi.page_size,
        .aux = 12 * (sql_abi.page_size / 512),
    })) return false;
    var disk_read_done = false;
    for (0..1_000_000) |_| {
        tickSqlPages(driver, allocator, pages, router, bus);
        while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
            if (message.kind != ipc.Kind.disk_complete or message.request_id != 0x5313) continue;
            if (message.status != 0 or message.block_id != verify_block) return false;
            disk_read_done = true;
        }
        if (disk_read_done) break;
        hal.cpuRelax();
    }
    const disk_rows = ipc.getBlock(&bus.router, verify_block, ipc.Program.sql_client, 0, sql_abi.page_size) orelse return false;
    return disk_read_done and eqlBytes(disk_rows[0..4], "TAB1") and
        readSqlGraphU32(disk_rows, 4) == 2 and
        readSqlGraphU32(disk_rows, 8) == 1 and readSqlGraphU32(disk_rows, 12) == 43 and
        readSqlGraphU32(disk_rows, 16) == 2 and readSqlGraphU32(disk_rows, 20) == 99;
}

fn runSqlPagesBlock() noreturn {
    const driver = loadBlock(driver_block_address) orelse {
        hal.print("[microcore] SQL PAGES DRIVER LOAD FAIL\r\n");
        hal.systemOff();
    };
    const allocator = loadBlock(buddy_memory_block_address) orelse {
        hal.print("[microcore] SQL PAGES BUDDY LOAD FAIL\r\n");
        hal.systemOff();
    };
    const pages = loadBlock(sql_pages_block_address) orelse {
        hal.print("[microcore] SQL PAGES MCB LOAD FAIL\r\n");
        hal.systemOff();
    };
    const sql_engine = loadBlock(sql_engine_block_address) orelse {
        hal.print("[microcore] SQL ENGINE MCB LOAD FAIL\r\n");
        hal.systemOff();
    };
    const router = loadBlock(storage_router_block_address) orelse {
        hal.print("[microcore] SQL PAGES ROUTER LOAD FAIL\r\n");
        hal.systemOff();
    };

    var bus: storage.BuddyBlocksSystemBus align(16) = .{};
    var command_block: [64]u8 align(16) = @splat(0);
    if (!ipc.register(&bus.router, ipc.Program.sql_client) or
        !ipc.registerBlock(&bus.router, 0x51, ipc.Program.sql_client, &command_block, command_block.len))
    {
        hal.print("[microcore] SQL PAGES CLIENT REGISTER FAIL\r\n");
        hal.systemOff();
    }
    const command: *align(1) sql_abi.PageCommand = @ptrCast(&command_block);
    command.* = .{ .page_number = 0 };

    _ = driver(@ptrCast(&bus), @sizeOf(storage.BuddyBlocksSystemBus));
    _ = allocator(@ptrCast(&bus), @sizeOf(storage.BuddyBlocksSystemBus));
    _ = pages(@ptrCast(&bus), @sizeOf(storage.BuddyBlocksSystemBus));
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_client,
        .target = ipc.Program.sql_pages,
        .kind = ipc.Kind.sql_pages_acquire,
        .request_id = 0x5201,
        .block_id = 0x51,
        .length = @sizeOf(sql_abi.PageCommand),
    })) {
        hal.print("[microcore] SQL PAGES ACQUIRE SUBMIT FAIL\r\n");
        hal.systemOff();
    }

    var control_returned = false;
    var page_block: ipc.BlockId = 0;
    var page_lease: u64 = 0;
    for (0..1_000_000) |_| {
        tickSqlPages(driver, allocator, pages, router, &bus);

        while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
            if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != 0x5201) continue;
            if (message.flags & sql_abi.page_data_flag != 0) {
                page_block = message.block_id;
            } else {
                const returned = ipc.getBlock(&bus.router, message.block_id, ipc.Program.sql_client, message.offset, message.length) orelse break;
                const result: *align(1) const sql_abi.PageCommand = @ptrCast(returned.ptr);
                if (message.status != @backingInt(sql_abi.Status.ok) or result.status != @backingInt(sql_abi.Status.ok)) {
                    hal.print("[microcore] SQL PAGES ACQUIRE FAIL\r\n");
                    hal.systemOff();
                }
                page_lease = result.lease_id;
                control_returned = true;
            }
        }
        if (!control_returned or page_block == 0) {
            hal.cpuRelax();
            continue;
        }

        const page = ipc.getBlock(&bus.router, page_block, ipc.Program.sql_client, 0, sql_abi.page_size) orelse {
            hal.print("[microcore] SQL PAGE BLOCK OWNERSHIP FAIL\r\n");
            hal.systemOff();
        };
        if (!eqlBytes(page[0..14], "SQL-PAGE-ZERO\n")) {
            hal.print("[microcore] SQL PAGE DATA FAIL\r\n");
            hal.systemOff();
        }

        @memcpy(page[0..15], "SQL-PAGE-WRITE\n");
        const stale_lease = page_lease +% 1;
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.sql_pages,
            .kind = ipc.Kind.sql_pages_mark_dirty,
            .request_id = 0x5207,
            .block_id = page_block,
            .length = sql_abi.page_size,
            .connection_id = @truncate(stale_lease >> 32),
            .aux = @truncate(stale_lease),
        })) {
            hal.print("[microcore] SQL STALE LEASE SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        var stale_rejected = false;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, &bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != 0x5207) continue;
                if (message.status != @backingInt(ipc.Status.access_denied) or message.block_id != page_block) {
                    hal.print("[microcore] SQL STALE LEASE ACCEPTED\r\n");
                    hal.systemOff();
                }
                stale_rejected = true;
            }
            if (stale_rejected) break;
            hal.cpuRelax();
        }
        if (!stale_rejected) {
            hal.print("[microcore] SQL STALE LEASE TIMEOUT\r\n");
            hal.systemOff();
        }
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.sql_pages,
            .kind = ipc.Kind.sql_pages_mark_dirty,
            .request_id = 0x5202,
            .block_id = page_block,
            .length = sql_abi.page_size,
            .connection_id = @truncate(page_lease >> 32),
            .aux = @truncate(page_lease),
        })) {
            hal.print("[microcore] SQL PAGE DIRTY SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        var dirty_returned = false;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, &bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != 0x5202) continue;
                if (message.status != 0 or message.block_id != page_block) {
                    hal.print("[microcore] SQL PAGE DIRTY FAIL\r\n");
                    hal.systemOff();
                }
                dirty_returned = true;
            }
            if (dirty_returned) break;
            hal.cpuRelax();
        }
        if (!dirty_returned) {
            hal.print("[microcore] SQL PAGE DIRTY TIMEOUT\r\n");
            hal.systemOff();
        }
        const dirty_page = ipc.getBlock(&bus.router, page_block, ipc.Program.sql_client, 0, sql_abi.page_size) orelse {
            hal.print("[microcore] SQL PAGE DIRTY OWNERSHIP FAIL\r\n");
            hal.systemOff();
        };
        if (!eqlBytes(dirty_page[0..15], "SQL-PAGE-WRITE\n")) {
            hal.print("[microcore] SQL PAGE DIRTY DATA FAIL\r\n");
            hal.systemOff();
        }
        command.* = .{ .page_number = 0 };
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.sql_pages,
            .kind = ipc.Kind.sql_pages_flush,
            .request_id = 0x5208,
            .block_id = 0x51,
            .length = @sizeOf(sql_abi.PageCommand),
        })) {
            hal.print("[microcore] SQL PINNED FLUSH SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        var pinned_flush_rejected = false;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, &bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != 0x5208) continue;
                if (message.status != @backingInt(sql_abi.Status.busy)) {
                    hal.print("[microcore] SQL PINNED FLUSH ACCEPTED\r\n");
                    hal.systemOff();
                }
                pinned_flush_rejected = true;
            }
            if (pinned_flush_rejected) break;
            hal.cpuRelax();
        }
        if (!pinned_flush_rejected) {
            hal.print("[microcore] SQL PINNED FLUSH TIMEOUT\r\n");
            hal.systemOff();
        }
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.sql_pages,
            .kind = ipc.Kind.sql_pages_release,
            .request_id = 0x5201,
            .block_id = page_block,
            .length = sql_abi.page_size,
            .connection_id = @truncate(page_lease >> 32),
            .aux = @truncate(page_lease),
        })) {
            hal.print("[microcore] SQL PAGE RELEASE SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        _ = router(@ptrCast(&bus.router), @sizeOf(@TypeOf(bus.router)));
        _ = pages(@ptrCast(&bus), @sizeOf(storage.BuddyBlocksSystemBus));
        if (!sqlBlockOwnedBy(&bus, page_block, ipc.Program.sql_pages)) {
            hal.print("[microcore] SQL PAGE RELEASE OWNER FAIL\r\n");
            hal.systemOff();
        }

        command.* = .{ .page_number = 0 };
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.sql_pages,
            .kind = ipc.Kind.sql_pages_flush,
            .request_id = 0x5203,
            .block_id = 0x51,
            .length = @sizeOf(sql_abi.PageCommand),
        })) {
            hal.print("[microcore] SQL PAGES FLUSH SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        var flush_returned = false;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, &bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind != ipc.Kind.sql_pages_complete or message.request_id != 0x5203) continue;
                if (message.status != @backingInt(sql_abi.Status.ok)) {
                    hal.print("[microcore] SQL PAGES FLUSH FAIL\r\n");
                    hal.systemOff();
                }
                flush_returned = true;
            }
            if (flush_returned) break;
            hal.cpuRelax();
        }
        if (!flush_returned) {
            hal.print("[microcore] SQL PAGES FLUSH TIMEOUT\r\n");
            hal.systemOff();
        }

        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.buddy_memory,
            .kind = ipc.Kind.buddy_allocate,
            .request_id = 0x5204,
            .aux = sql_abi.page_size,
        })) {
            hal.print("[microcore] SQL VERIFY ALLOC SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        var verify_block: ipc.BlockId = 0;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, &bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind == ipc.Kind.buddy_allocated and message.request_id == 0x5204 and message.status == 0) verify_block = message.block_id;
            }
            if (verify_block != 0) break;
            hal.cpuRelax();
        }
        if (verify_block == 0 or !ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.disk,
            .kind = ipc.Kind.disk_read,
            .request_id = 0x5205,
            .block_id = verify_block,
            .length = sql_abi.page_size,
            .aux = 0,
        })) {
            hal.print("[microcore] SQL VERIFY READ SUBMIT FAIL\r\n");
            hal.systemOff();
        }
        var verify_read = false;
        for (0..1_000_000) |_| {
            tickSqlPages(driver, allocator, pages, router, &bus);
            while (ipc.receive(&bus.router, ipc.Program.sql_client)) |message| {
                if (message.kind == ipc.Kind.disk_complete and message.request_id == 0x5205 and message.status == 0) verify_read = true;
            }
            if (verify_read) break;
            hal.cpuRelax();
        }
        const disk_page = ipc.getBlock(&bus.router, verify_block, ipc.Program.sql_client, 0, sql_abi.page_size) orelse {
            hal.print("[microcore] SQL VERIFY BLOCK RETURN FAIL\r\n");
            hal.systemOff();
        };
        if (!verify_read or !eqlBytes(disk_page[0..15], "SQL-PAGE-WRITE\n")) {
            hal.print("[microcore] SQL PAGE PERSISTENCE FAIL\r\n");
            hal.systemOff();
        }
        if (!verifySqlBlockGraph(driver, allocator, pages, router, &bus, command_block[0..], verify_block)) {
            hal.print("[microcore] SQL BLOCK GRAPH FAIL\r\n");
            hal.systemOff();
        }
        if (!verifySqlEngineViaBlocks(sql_engine, driver, allocator, pages, router, &bus, command_block[0..], verify_block)) {
            hal.print("[microcore] SQL ENGINE BLOCK ROUNDTRIP FAIL\r\n");
            hal.systemOff();
        }
        _ = ipc.send(&bus.router, .{
            .source = ipc.Program.sql_client,
            .target = ipc.Program.buddy_memory,
            .kind = ipc.Kind.buddy_free,
            .request_id = 0x5206,
            .block_id = verify_block,
        });
        _ = router(@ptrCast(&bus.router), @sizeOf(@TypeOf(bus.router)));
        _ = allocator(@ptrCast(&bus), @sizeOf(storage.BuddyBlocksSystemBus));
        hal.print("[microcore] SQL BLOCK GRAPH PASS pages=4 rows=2 index=2 update=durable reload=ok\r\n");
        hal.print("[microcore] SQL ENGINE MCB PASS threads=0 create+insert+select=2 block-pages=2 disk-reload+select=2\r\n");
        hal.print("[microcore] SQL PAGES IPC PASS read=4096 stale-lease=denied pinned-flush=busy write+flush=persisted release=ok\r\n");
        hal.systemOff();
    }
    hal.print("[microcore] SQL PAGES TIMEOUT\r\n");
    hal.systemOff();
}

fn hasVirtioBlockDevice() bool {
    for (0..32) |slot| {
        const candidate = if (x86_64) 0xfeb0_0000 + slot * 0x200 else 0x0a00_0000 + slot * 0x200;
        const magic: *volatile u32 = @ptrFromInt(candidate);
        const version: *volatile u32 = @ptrFromInt(candidate + 4);
        const device_id: *volatile u32 = @ptrFromInt(candidate + 8);
        if (magic.* == 0x7472_6976 and version.* >= 2 and device_id.* == 2) return true;
    }
    return false;
}

fn runStoragePrograms() noreturn {
    const driver = loadBlock(driver_block_address) orelse {
        hal.print("[microcore] VIRTIO BLK DRIVER BLOCK FAIL\r\n");
        hal.systemOff();
    };
    const buddy_memory_header: *const BlockHeader = @ptrFromInt(buddy_memory_block_address);
    if (eqlBytes(&buddy_memory_header.magic, "MCB1")) {
        const buddy_memory = loadBlock(buddy_memory_block_address) orelse {
            hal.print("[microcore] BUDDY MEMORY BLOCK FAIL\r\n");
            hal.systemOff();
        };
        const buddy_store = loadBlock(buddy_store_block_address) orelse {
            hal.print("[microcore] BUDDY STORE BLOCK FAIL\r\n");
            hal.systemOff();
        };
        const router = loadBlock(storage_router_block_address) orelse {
            hal.print("[microcore] STORAGE ROUTER BLOCK FAIL\r\n");
            hal.systemOff();
        };
        var buddy_bus: storage.BuddyBlocksSystemBus align(16) = .{};
        var last_buddy_progress: u32 = 0;
        hal.print("[microcore] BUDDY MEMORY START capacity=8388608 max_block=1048576\r\n");
        while (true) {
            const memory: [*]u8 = @ptrCast(&buddy_bus);
            _ = driver(memory, @sizeOf(storage.BuddyBlocksSystemBus));
            _ = buddy_memory(memory, @sizeOf(storage.BuddyBlocksSystemBus));
            _ = buddy_store(memory, @sizeOf(storage.BuddyBlocksSystemBus));
            _ = router(@ptrCast(&buddy_bus.router), @sizeOf(@TypeOf(buddy_bus.router)));
            if (buddy_bus.progress != last_buddy_progress) {
                last_buddy_progress = buddy_bus.progress;
                printNumber("[microcore] BUDDY PROGRESS=", last_buddy_progress, "\r\n");
            }
            if (buddy_bus.status == 0x4255_4459) {
                hal.print("[microcore] BUDDY RAM+DISK PASS bytes=1048576 hash=sha256\r\n");
                hal.systemOff();
            }
            if (buddy_bus.status == 0x4255_44ff) {
                hal.print("[microcore] BUDDY RAM+DISK FAIL\r\n");
                printNumber("[microcore] BUDDY ERROR=", buddy_bus.error_code, "\r\n");
                hal.systemOff();
            }
            if (buddy_bus.error_code != 0 and buddy_bus.status == 0) {
                hal.print("[microcore] BUDDY DISK INIT FAIL\r\n");
                printNumber("[microcore] BUDDY ERROR=", buddy_bus.error_code, "\r\n");
                hal.systemOff();
            }
            hal.cpuRelax();
        }
    }
    const reader = loadBlock(pingpong_block_address) orelse {
        hal.print("[microcore] DISK READER BLOCK FAIL\r\n");
        hal.systemOff();
    };
    const memory: [*]u8 = @ptrCast(&storage_bus);
    hal.print("[microcore] DISK DRIVER START block_size=4096\r\n");
    while (true) {
        _ = driver(memory, @sizeOf(storage.StorageBus));
        const result = reader(memory, @sizeOf(storage.StorageBus));
        if (storage_bus.driver_failed) {
            hal.print("[microcore] VIRTIO BLK INIT FAIL\r\n");
            printNumber("[microcore] VIRTIO BLK ERROR=", storage_bus.driver_error, "\r\n");
            hal.systemOff();
        }
        if (result == 1) {
            hal.print("[microcore] DISK BLOCK PASS block=0 size=4096\r\n");
            hal.systemOff();
        }
        if (result > 1) {
            hal.print("[microcore] DISK BLOCK FAIL\r\n");
            hal.systemOff();
        }
        hal.cpuRelax();
    }
}

fn runNetworkApplication(config: *[48]u8, handoff: ?*const disk_boot.Handoff, images: []const disk_boot.RoutineImage, device: ?SectorDevice, blocks: ?abi.storage.BlockStore, heap: ?[]u8) noreturn {
    hal.print("[microcore] network application boot\r\n");
    network_bus.acpi_rsdp = if (handoff) |boot| boot.acpi_rsdp else 0;
    const driver = (if (handoff) |boot| loadBlockSized(boot.network_driver.address, boot.network_driver.size) else loadBlock(driver_block_address)) orelse {
        hal.print("[microcore] network application: driver missing\r\n");
        hal.systemOff();
    };
    const bus_bytes: [*]u8 = @ptrCast(&network_bus);
    var initialized = false;
    var passed = false;
    var next_report: u64 = 0;
    const counter_frequency = readCounterFrequency();
    const reactor_mod = @import("reactor.zig");
    const idle_spin_budget: u32 = 2048;
    const max_idle_ticks: u64 = @max(counter_frequency / 500, 1); // 2 ms ceiling when completely idle
    const HwClock = struct {
        pub fn now(_: *@This()) u64 {
            return readCounter();
        }
    };
    const HwWakeup = struct {
        pub fn cpuRelax(_: *@This()) void {
            hal.cpuRelax();
        }
        pub fn maskInterrupts(_: *@This()) void {
            hal.maskInterrupts();
        }
        pub fn unmaskInterrupts(_: *@This()) void {
            hal.unmaskInterrupts();
        }
        pub fn waitForTimerMasked(_: *@This(), ticks: u64) void {
            hal.waitForTimerMasked(ticks);
        }
    };
    var hw_clock: HwClock = .{};
    var hw_wakeup: HwWakeup = .{};
    var net_reactor = reactor_mod.Reactor(HwClock, HwWakeup, 16).init(&hw_clock, &hw_wakeup, idle_spin_budget, max_idle_ticks);
    hal.enableVirtualTimer();
    while (true) {
        if (builtin.cpu.arch == .aarch64) hal.checkBootStack();
        const frames_before = network_bus.received +% network_bus.transmitted;
        network_bus.clock_ticks = readCounter();
        network_bus.ticks_per_second = counter_frequency;
        _ = driver(bus_bytes, @sizeOf(NetworkBus));
        if (network_bus.driver_failed) {
            printNumber("[microcore] network application: driver failure error=", network_bus.driver_error, " ");
            printNumber("value=", network_bus.driver_value, "\r\n");
            hal.systemOff();
        }
        if (network_bus.link_ready) {
            if (!initialized) {
                hal.print("[microcore] network application driver ready\r\n");
                boot_rutines.network_app.init(&network_bus, config, device, blocks, heap, hal.core_count, readCounter, images) catch |err| {
                    printGuestError(err);
                    hal.systemOff();
                };
                hal.print("[microcore] network application routines ready\r\n");
                initialized = true;
            }
            const complete = boot_rutines.network_app.tick() catch |err| {
                printGuestError(err);
                hal.systemOff();
            };
            if (!complete and network_bus.clock_ticks >= next_report) {
                next_report = network_bus.clock_ticks + network_bus.ticks_per_second * 5;
                boot_rutines.network_app.report();
            }
            if (complete and !passed) {
                printNumber(boot_rutines.network_app.completion_marker, net.meshNode(network_bus.local_mac).?, "\r\n");
                passed = true;
            }
        }
        // Work-conserving adaptive-poll reactor: never parks while any frame moved
        // or TX/RX rings have queued work; spins briefly on bursts before tickless WFI.
        const frames_moved: usize = @intCast((network_bus.received +% network_bus.transmitted) -% frames_before);
        const rx_queued: usize = (network_bus.rx.tail + net.ring_capacity - network_bus.rx.head) % net.ring_capacity;
        const tx_queued: usize = (network_bus.tx.tail + net.ring_capacity - network_bus.tx.head) % net.ring_capacity;
        _ = net_reactor.step(.{
            .rx_ready = frames_moved + rx_queued,
            .tx_ready = tx_queued,
        }, null, null);
    }
}

fn printGuestError(err: anyerror) void {
    hal.print("[microcore] network application: ");
    hal.print(@errorName(err));
    hal.print("\r\n");
}

fn runNetworkPrograms() noreturn {
    const driver = loadBlock(driver_block_address) orelse {
        hal.print("[microcore] NET DRIVER BLOCK FAIL\r\n");
        hal.systemOff();
    };
    const bus_memory: [*]u8 = @ptrCast(&network_bus);
    const tcp_header: *const BlockHeader = @ptrFromInt(tcp_stack_block_address);
    if (eqlBytes(&tcp_header.magic, "MCB1")) {
        const tcp_stack = loadBlock(tcp_stack_block_address) orelse {
            hal.print("[microcore] TCP STACK BLOCK FAIL\r\n");
            hal.systemOff();
        };
        const http_server = loadBlock(http_server_block_address) orelse {
            hal.print("[microcore] HTTP SERVER BLOCK FAIL\r\n");
            hal.systemOff();
        };
        const router_header: *const BlockHeader = @ptrFromInt(message_router_block_address);
        const router = if (eqlBytes(&router_header.magic, "MCB1")) loadBlock(message_router_block_address) else null;
        const zrun_header: *const BlockHeader = @ptrFromInt(zrun_handler_block_address);
        const zrun_handler = if (eqlBytes(&zrun_header.magic, "MCB1")) loadBlock(zrun_handler_block_address) else null;
        if (router == null) hal.print("[microcore] MESSAGE ROUTER NOT LOADED\r\n");
        if (zrun_handler == null) {
            hal.print("[microcore] ZRUN HTTP HANDLER BLOCK FAIL\r\n");
            hal.systemOff();
        }
        if (router) |router_entry| {
            if (verifyRouter(router_entry)) {
                hal.print("[microcore] MESSAGE ROUTER PASS zero-copy=1\r\n");
            } else {
                hal.print("[microcore] MESSAGE ROUTER FAIL\r\n");
                hal.systemOff();
            }
        }
        var announced_tcp = false;
        var announced_http_pass = false;
        hal.print("[microcore] TCP DRIVER START\r\n");
        while (true) {
            network_bus.clock_ticks = readCounter();
            network_bus.ticks_per_second = readCounterFrequency();
            _ = driver(bus_memory, @sizeOf(NetworkBus));
            _ = tcp_stack(bus_memory, @sizeOf(NetworkBus));
            _ = http_server(bus_memory, @sizeOf(NetworkBus));
            _ = zrun_handler.?(bus_memory, @sizeOf(NetworkBus));
            if (router) |router_entry| {
                _ = router_entry(@ptrCast(&network_bus.router), @sizeOf(@TypeOf(network_bus.router)));
            }
            if (network_bus.link_ready and !announced_tcp) {
                hal.print("[microcore] HTTP READY port=80\r\n");
                announced_tcp = true;
            }
            if (network_bus.driver_failed) {
                hal.print("[microcore] VIRTIO NET INIT FAIL\r\n");
                printNumber("[microcore] NET ERROR=", network_bus.driver_error, "\r\n");
                hal.systemOff();
            }
            if (network_bus.app_status == 0x4854_5450 and network_bus.tcp_bytes_sent >= 100 and network_bus.transmitted >= 5) {
                if (!announced_http_pass) {
                    hal.print("[microcore] ZRUN HTTP PASS\r\n");
                    announced_http_pass = true;
                }
            }
            hal.cpuRelax();
        }
    }
    const pingpong = loadBlock(pingpong_block_address) orelse {
        hal.print("[microcore] PINGPONG BLOCK FAIL\r\n");
        hal.systemOff();
    };
    var announced = false;
    var mesh_passed = false;
    while (true) {
        network_bus.clock_ticks = readCounter();
        network_bus.ticks_per_second = readCounterFrequency();
        _ = driver(bus_memory, @sizeOf(NetworkBus));
        if (network_bus.link_ready and !announced) {
            hal.print("[microcore] UDP READY port=19007\r\n");
            announced = true;
        }
        _ = pingpong(bus_memory, @sizeOf(NetworkBus));
        if (network_bus.driver_failed) {
            hal.print("[microcore] VIRTIO NET INIT FAIL\r\n");
            printNumber("[microcore] NET ERROR=", network_bus.driver_error, "\r\n");
            printNumber("[microcore] NET VALUE=", network_bus.driver_value, "\r\n");
            hal.systemOff();
        }
        if (net.meshNode(network_bus.local_mac)) |id| {
            const peers: u8 = ((1 << net.mesh_nodes) - 1) ^ (@as(u8, 1) << @intCast(id - 1));
            if (!mesh_passed and network_bus.mesh_replies == peers) {
                printNumber("[microcore] UDP MESH PASS node=", id, "\r\n");
                mesh_passed = true;
            }
        }
        if (network_bus.echoed > 0 and network_bus.transmitted > network_bus.arp_replies) {
            hal.print("[microcore] UDP PINGPONG PASS\r\n");
            hal.systemOff();
        }
        hal.cpuRelax();
    }
}

fn eqlBytes(left: []const u8, right: []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_byte, right_byte| {
        if (left_byte != right_byte) return false;
    }
    return true;
}

export fn baremetal_main(core_id: u64) callconv(.c) noreturn {
    if (core_id == 0) {
        hal.initSerial();
        if (pci_probe_options.enabled) {
            @import("diagnostics/pci_probe.zig").run(multiboot_info_address);
            hal.systemOff();
        }
        crypto_driver.init();
        if (!@import("rutineset").security.selfTest()) @panic("Revolution crypto self-test failed");
        hal.initDistributor();
        setupDemoRegions();
    }
    hal.initCpuInterface(@intCast(core_id));
    printCoreLine("[microcore] CPU ", core_id, " READY\r\n");
    hal.markReady(@intCast(core_id));

    var core = makeLocalCore(@intCast(core_id));
    if (core_id == 0) {
        var report: [64]u8 = undefined;
        const prefix = "[microcore] CPU start status: ";
        @memcpy(report[0..prefix.len], prefix);
        var report_len = prefix.len;
        var id: u8 = 1;
        while (id < hal.core_count) : (id += 1) {
            const status = hal.startSecondary(id);
            report[report_len] = if (status == 0) '+' else '!';
            report_len += 1;
        }
        @memcpy(report[report_len..][0..2], "\r\n");
        report_len += 2;
        hal.print(report[0..report_len]);
        if (hal.core_count == 1) hal.print("[microcore] CORE MODE=single-vcpu cooperative-secondary\r\n");

        var attempts: u32 = 0;
        const expected_ready_mask = (@as(u32, 1) << @intCast(hal.core_count)) - 1;
        while (hal.readyMask() != expected_ready_mask and attempts < 50_000_000) : (attempts += 1) {
            hal.cpuRelax();
        }
        printHexMask("[microcore] READY mask=0x", hal.readyMask(), "\r\n");
        const secondary_mask = expected_ready_mask & ~@as(u32, 1);
        while (hal.idleMask() & secondary_mask != secondary_mask) hal.cpuRelax();

        if (builtin.cpu.arch == .aarch64 or builtin.cpu.arch == .x86_64) {
            const handoff: *disk_boot.Handoff = @ptrFromInt(disk_boot.address);
            if (eqlBytes(&handoff.magic, &disk_boot.magic)) {
                runDiskBoot(handoff) catch |err| {
                    hal.print("[microcore] BUDDY DISK BOOT FAIL ");
                    hal.print(@errorName(err));
                    hal.print("\r\n");
                };
                hal.systemOff();
            }
        }

        if (@hasDecl(boot_rutines, "network_app") and boot_rutines.network_app.enabled) {
            const config: *[48]u8 = @ptrFromInt(0x4e00_0000);
            if (!boot_rutines.network_app.needs_disk and boot_rutines.network_app.accepts(config))
                runNetworkApplication(config, null, &.{}, null, null, null);
        }

        if (boot_rutines.enabled) {
            if (boot_rutines.isolation == .hardware and !hal.mmu.supports_address_spaces) {
                hal.print("[microcore] RutineSet requires guest address spaces\r\n");
            } else if (boot_rutines.run(hal.core_count)) {
                hal.print("[microcore] RUTINESET BOOT PASS\r\n");
            } else {
                hal.print("[microcore] RUTINESET BOOT FAIL\r\n");
            }
            hal.systemOff();
        }

        if (builtin.cpu.arch == .aarch64) {
            isolation_check.check() catch |err| @panic(@errorName(err));
            hal.print("[revolution] EL0 MAP READ WRITE REVOKE PASS\r\n");
            hal.print("[revolution] EL0 ISOLATION SUITE PASS\r\n");
            domain_check.check() catch |err| @panic(@errorName(err));
            hal.print("[revolution] OWNER INTERCORE PASS 256\r\n");
        }
        var all_requests_ok = demo_regions_ready;
        var cooperative_secondary = makeLocalCore(1);
        var request_index: u64 = 0;
        var min_round_trip: u64 = ~@as(u64, 0);
        var max_round_trip: u64 = 0;
        var total_round_trip: u64 = 0;
        while (request_index < 1000) : (request_index += 1) {
            const request_id = request_index + 0x4d43;
            const handler_id: u16 = @intCast(request_index % 3 + 1);
            var request = Message{
                .request_id = request_id,
                .source_core = 0,
                .target_core = 1,
                .handler_id = handler_id,
            };
            switch (handler_id) {
                1 => @import("core/message.zig").setI64Pair(&request, @intCast(request_index), 1),
                2 => {
                    request.region_id = 1;
                    request.length = 4;
                },
                3 => {
                    request.region_id = 2;
                    request.region_out_id = 3;
                    request.length = 4;
                },
                else => unreachable,
            }
            const start_counter = readCounter();
            if (!requests[1].push(request)) {
                all_requests_ok = false;
                break;
            }
            hal.sendWakeIpi(1);
            var response: ?Message = null;
            while (response == null) {
                if (hal.core_count == 1) {
                    _ = cooperative_secondary.step();
                    response = replies[0].pop();
                } else {
                    response = replies[0].pop();
                    if (response == null) {
                        hal.maskInterrupts();
                        response = replies[0].pop();
                        if (response == null) hal.waitForInterruptMasked();
                        hal.unmaskInterrupts();
                    }
                }
            }
            const elapsed = readCounter() - start_counter;
            min_round_trip = @min(min_round_trip, elapsed);
            max_round_trip = @max(max_round_trip, elapsed);
            total_round_trip += elapsed;
            const result = response.?;
            const value = @as(*align(1) const i64, @ptrCast(&result.payload[0])).*;
            const expected_value: i64 = switch (handler_id) {
                1 => @intCast(request_index + 1),
                2 => 31810,
                3 => 4,
                else => unreachable,
            };
            if (result.request_id != request_id or result.source_core != 1 or result.handler_id != handler_id or result.status != @backingInt(MessageStatus.ok) or value != expected_value) all_requests_ok = false;
            if (!all_requests_ok) break;
            if (hal.core_count > 1 and request_index + 1 < 1000) {
                while (hal.idleMask() & 0x02 == 0) hal.cpuRelax();
            }
        }
        for (copy_source, copy_destination) |source_byte, destination_byte| {
            if (source_byte != destination_byte) all_requests_ok = false;
        }
        if (all_requests_ok) {
            for (hw_block_addresses) |block_address| {
                if (runHwBlock(block_address)) {
                    hal.print("[microcore] NATIVE PROGRAM PASS memory=64\r\n");
                } else {
                    hal.print("[microcore] NATIVE PROGRAM FAIL\r\n");
                    all_requests_ok = false;
                }
            }
        } else {
            hal.print("[microcore] REQUEST TEST FAIL\r\n");
            all_requests_ok = false;
        }
        if (all_requests_ok) {
            const counter_frequency = readCounterFrequency();
            printNumber("[microcore] QEMU round-trip min_us=", min_round_trip * 1_000_000 / counter_frequency, "\r\n");
            printNumber("[microcore] QEMU round-trip avg_us=", (total_round_trip / 1000) * 1_000_000 / counter_frequency, "\r\n");
            printNumber("[microcore] QEMU round-trip max_us=", max_round_trip * 1_000_000 / counter_frequency, "\r\n");
            printCoreLine("[microcore] QEMU MVP PASS requests=", request_index, " handlers=sum,checksum,copy\r\n");
            const sql_pages_header: *const BlockHeader = @ptrFromInt(sql_pages_block_address);
            if (eqlBytes(&sql_pages_header.magic, "MCB1")) runSqlPagesBlock();
            const sql_header: *const BlockHeader = @ptrFromInt(sql_frontend_block_address);
            if (eqlBytes(&sql_header.magic, "MCB1")) runSqlFrontendBlock();
            // The ARM MMIO probe faults on RISC-V virt, which has no matching driver here.
            if (!riscv64 and hasVirtioBlockDevice()) runStoragePrograms();
            const driver_header: *const BlockHeader = @ptrFromInt(driver_block_address);
            if (eqlBytes(&driver_header.magic, "MCB1")) runNetworkPrograms();
            const zrun_header: *const BlockHeader = @ptrFromInt(zrun_vm_block_address);
            if (eqlBytes(&zrun_header.magic, "MCB1")) {
                if (!runZrunBlock(zrun_vm_block_address)) {
                    hal.print("[microcore] ZRUN BYTECODE FAIL\r\n");
                } else if (zrun_header.version == 2) {
                    if (runZrunBlock(zrun_vm_second_block_address)) {
                        hal.print("[microcore] ZRUN RELOCATION PASS\r\n");
                    } else {
                        hal.print("[microcore] ZRUN BYTECODE RELOCATION FAIL\r\n");
                    }
                }
                if (runRelocationProbe()) {
                    hal.print("[microcore] MCB2 RELOCATION PASS\r\n");
                } else {
                    hal.print("[microcore] MCB2 RELOCATION FAIL\r\n");
                }
            }
            hal.systemOff();
        } else {
            hal.print("[microcore] QEMU MVP FAIL\r\n");
        }
    } else {
        while (true) {
            if (builtin.cpu.arch == .aarch64 and core_id == 1) domain_check.serve();
            const responses_before = core.responses_sent;
            core.step();
            if (core.responses_sent != responses_before) hal.sendWakeIpi(0);
            if (core.pending_len == 0 and requests[core_id].isEmpty() and !(builtin.cpu.arch == .aarch64 and core_id == 1 and domain_check.pending())) {
                hal.maskInterrupts();
                if (core.pending_len == 0 and requests[core_id].isEmpty() and !(builtin.cpu.arch == .aarch64 and core_id == 1 and domain_check.pending())) {
                    hal.markIdle(@intCast(core_id));
                    hal.waitForInterruptMasked();
                    hal.clearIdle(@intCast(core_id));
                }
                hal.unmaskInterrupts();
            }
        }
    }

    while (true) hal.cpuRelax();
}

export fn irq_handler_zig() callconv(.c) void {
    hal.irqHandler();
}
