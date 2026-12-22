const std = @import("std");
const builtin = @import("builtin");
const uefi = std.os.uefi;
const boot = @import("disk_boot_abi");
const buddy = @import("boot_buddy.zig");

const kernel_base: usize = if (builtin.cpu.arch == .x86_64) 0x0010_0000 else 0x4008_0000;
const page_size = 4096;
var read_buffer: [1024 * 1024]u8 align(4096) = undefined;
var memory_map: [64 * 1024]u8 align(8) = undefined;

const FileSource = struct {
    file: *uefi.protocol.File,

    pub fn readAt(self: FileSource, offset: u64, target: []u8) !void {
        try self.file.setPosition(offset);
        var remaining = target;
        while (remaining.len != 0) {
            const count = try self.file.read(remaining);
            if (count == 0) return error.TruncatedBootFile;
            remaining = remaining[count..];
        }
    }
};

pub fn main() uefi.Status {
    start() catch |err| {
        log("Revolution disk boot failed: ");
        if (uefi.system_table.con_out) |out| {
            var message: [128:0]u16 = @splat(0);
            const name = @errorName(err);
            for (name[0..@min(name.len, 127)], 0..) |byte, i| message[i] = byte;
            _ = out.outputString(&message) catch {};
        }
        log("\r\n");
        return .load_error;
    };
    unreachable;
}

fn log(comptime text: []const u8) void {
    if (uefi.system_table.con_out) |out|
        _ = out.outputString(std.unicode.utf8ToUtf16LeStringLiteral(text)) catch {};
}

fn start() !noreturn {
    log("[efi] Revolution UEFI boot start\r\n");
    const services = uefi.system_table.boot_services orelse return error.NoBootServices;
    const loaded = try services.handleProtocol(uefi.protocol.LoadedImage, uefi.handle) orelse return error.NoLoadedImage;
    const volume = try services.handleProtocol(uefi.protocol.SimpleFileSystem, loaded.device_handle orelse return error.NoDevice) orelse return error.NoFileSystem;
    const root = try volume.openVolume();
    defer root.close() catch {};
    const root_file = try root.open(std.unicode.utf8ToUtf16LeStringLiteral("BOOTROOT.BIN"), .read, .{});
    defer root_file.close() catch {};
    var digest: boot.Hash = undefined;
    try (FileSource{ .file = root_file }).readAt(0, &digest);

    const container = try root.open(std.unicode.utf8ToUtf16LeStringLiteral("PROGRAMS.BDY"), .read, .{});
    defer container.close() catch {};
    const reader = try buddy.Reader(FileSource).open(.{ .file = container });
    const encoded = try reader.get(digest, &read_buffer);
    if (encoded.len < @sizeOf(boot.Manifest)) return error.TruncatedManifest;
    var manifest: boot.Manifest = undefined;
    @memcpy(std.mem.asBytes(&manifest), encoded[0..@sizeOf(boot.Manifest)]);
    try validate(manifest);

    const load_base = manifest.records[0].address;
    if (manifest.records[0].kind != .kernel or load_base % page_size != 0) return error.InvalidKernelRange;
    const pages = std.mem.alignForward(usize, manifest.kernel_end - load_base, page_size) / page_size;
    log("[efi] allocating kernel\r\n");
    const kernel = try services.allocatePages(.{ .address = @ptrFromInt(load_base) }, .loader_code, pages);
    errdefer services.freePages(kernel) catch {};
    @memset(std.mem.sliceAsBytes(kernel), 0);

    // The first page holds Handoff. Keep the x86 stack above it.
    const handoff_page_count: usize = if (builtin.cpu.arch == .x86_64) 1 + 2 * 1024 * 1024 / page_size else 1;
    log("[efi] allocating handoff\r\n");
    const handoff_pages = try services.allocatePages(.{ .address = @ptrFromInt(boot.address) }, .loader_data, handoff_page_count);
    errdefer services.freePages(handoff_pages) catch {};
    const handoff: *boot.Handoff = @ptrCast(handoff_pages.ptr);
    handoff.* = .{ .magic = boot.magic, .count = 0, .images = @splat(.{}), .options = manifest.options };
    handoff.acpi_rsdp = acpiRsdp();

    const Page = uefi.Page;
    var program_pages: [boot.max_images][]align(page_size) Page = undefined;
    var program_count: usize = 0;
    errdefer for (program_pages[0..program_count]) |allocated| services.freePages(allocated) catch {};
    for (manifest.records[0..manifest.count]) |record| {
        const block = try reader.get(record.hash, &read_buffer);
        if (record.size > block.len) return error.TruncatedProgram;
        const destination: [*]u8 = switch (record.kind) {
            .kernel => @ptrFromInt(record.address),
            .owner, .routine, .disk_driver, .network_driver => blk: {
                const span = boot.mcbMemorySize(block[0..record.size]) orelse return error.InvalidMcbSize;
                const allocated = try services.allocatePages(.any, .loader_code, std.mem.alignForward(usize, span, page_size) / page_size);
                const address = @intFromPtr(allocated.ptr);
                program_pages[program_count] = allocated;
                program_count += 1;
                const image: boot.Image = .{
                    .address = address,
                    .size = record.size,
                    .member = record.member,
                    .set_id = record.set_id,
                };
                switch (record.kind) {
                    .disk_driver => {
                        handoff.disk_driver = image;
                        handoff.scratch_lba = @intCast(record.address);
                    },
                    .network_driver => handoff.network_driver = image,
                    .owner, .routine => {
                        handoff.images[handoff.count] = image;
                        handoff.count += 1;
                    },
                    else => unreachable,
                }
                break :blk @ptrFromInt(address);
            },
            else => unreachable,
        };
        @memcpy(destination[0..record.size], block[0..record.size]);
    }
    if (handoff.network_driver.address != 0) {
        log("[efi] loading NODECFG.BIN\r\n");
        const node_config = try root.open(std.unicode.utf8ToUtf16LeStringLiteral("NODECFG.BIN"), .read, .{});
        defer node_config.close() catch {};
        try (FileSource{ .file = node_config }).readAt(0, &handoff.application_config);
        if (std.mem.eql(u8, handoff.application_config[0..8], "EBSNODE1")) {
            // The NVMe driver selects the separate Nitro EBS device. Its data starts
            // at LBA 0; the embedded boot image's Buddy offset does not apply.
            handoff.scratch_lba = 0;
            log("[efi] EBS data volume base LBA=0\r\n");
        }
    }
    const application_heap = blk: {
        const heap_size = @as(usize, manifest.options.application_heap_mib) * boot.mib;
        if (heap_size == 0) break :blk null;
        log("[efi] allocating application heap\r\n");
        const pages_for_heap = try services.allocatePages(.any, .loader_data, heap_size / page_size);
        handoff.application_heap = .{ .address = @intFromPtr(pages_for_heap.ptr), .size = heap_size };
        break :blk pages_for_heap;
    };
    errdefer if (application_heap) |allocated| services.freePages(allocated) catch {};
    log("Revolution: Buddy manifest, kernel and MCB blocks verified\r\n");
    for (0..2) |_| {
        const map = try services.getMemoryMap(&memory_map);
        services.exitBootServices(uefi.handle, map.info.key) catch |err| switch (err) {
            error.InvalidParameter => continue,
            else => return err,
        };
        jump(manifest.entry, @intFromPtr(handoff_pages.ptr) + handoff_page_count * page_size);
    }
    return error.MemoryMapChanged;
}

fn acpiRsdp() u64 {
    const tables = uefi.system_table.configuration_table[0..uefi.system_table.number_of_table_entries];
    for (tables) |table| {
        if (table.vendor_guid.eql(uefi.tables.ConfigurationTable.acpi_20_table_guid))
            return @intFromPtr(table.vendor_table);
    }
    for (tables) |table| {
        if (table.vendor_guid.eql(uefi.tables.ConfigurationTable.acpi_10_table_guid))
            return @intFromPtr(table.vendor_table);
    }
    return 0;
}

fn validate(manifest: boot.Manifest) !void {
    if (!std.mem.eql(u8, &manifest.magic, &boot.magic) or manifest.options.reserved_low != 0 or manifest.options.reserved_high != 0 or
        manifest.count == 0 or manifest.count > boot.max_images or manifest.kernel_end > boot.address or
        manifest.entry < kernel_base or manifest.entry >= manifest.kernel_end)
        return error.InvalidBootManifest;

    var kernel_end: u64 = kernel_base;
    var entry_loaded = false;
    var owner = false;
    var disk_driver = false;
    var network_driver = false;
    var routines: usize = 0;
    for (manifest.records[0..manifest.count]) |record| {
        if (record.size == 0 or record.size > read_buffer.len or record.reserved != 0) return error.InvalidProgramSize;
        if (record.kind != .routine and (@as(u16, @bitCast(record.member.flags)) != 0 or record.member.endpoint != 0 or record.set_id != 0)) return error.InvalidImageMetadata;
        switch (record.kind) {
            .kernel => {
                if (owner or record.address < kernel_end or record.address >= manifest.kernel_end or
                    record.size > manifest.kernel_end - record.address) return error.InvalidKernelRange;
                kernel_end = record.address + record.size;
                if (manifest.entry >= record.address and manifest.entry < kernel_end) entry_loaded = true;
            },
            .owner => {
                if (!entry_loaded or owner or record.address != 0) return error.InvalidOwnerBlock;
                owner = true;
            },
            .routine => {
                if (!owner or record.address != 0 or record.member.flags.reserved != 0 or
                    (record.member.endpoint == 0 and (@as(u16, @bitCast(record.member.flags)) != 0 or record.set_id != 0))) return error.InvalidRoutineBlock;
                routines += 1;
            },
            .disk_driver => {
                if (disk_driver or !owner or record.address == 0 or record.address > std.math.maxInt(u32))
                    return error.InvalidDiskDriver;
                disk_driver = true;
            },
            .network_driver => {
                if (!disk_driver or network_driver or record.address != 0) return error.InvalidNetworkDriver;
                network_driver = true;
            },
            else => return error.InvalidImageKind,
        }
    }
    if (routines == 0) return error.EmptyRoutineSet;
    if ((manifest.options.probe_storage or manifest.options.probe_buddy) and !disk_driver) return error.InvalidDiskDriver;
    if (manifest.options.application_heap_mib != 0 and !network_driver and !manifest.options.probe_buddy) return error.InvalidNetworkDriver;
}

fn jump(entry: u64, stack_top: usize) noreturn {
    if (builtin.cpu.arch == .x86_64) {
        // Keep the allocated handoff pages as a private kernel stack after
        // ExitBootServices; efi_kernel_entry installs the Revolution GDT/map.
        asm volatile (
            \\cli
            \\cld
            \\jmp *%[entry]
            :
            : [entry] "{rax}" (entry), [stack] "{rdi}" (stack_top),
            : .{ .memory = true });
    } else {
        // AAVMF and QEMU virt run this EFI application in EL1 with identity-mapped RAM.
        // Restore the bare-metal entry environment after ExitBootServices.
        asm volatile (
            \\msr daifset, #15
            \\dsb sy
            \\ic iallu
            \\dsb sy
            \\isb
            \\mrs x9, sctlr_el1
            \\bic x9, x9, #1
            \\msr sctlr_el1, x9
            \\isb
            \\br %[entry]
            :
            : [entry] "r" (entry),
            : .{ .x9 = true, .memory = true });
    }
    unreachable;
}
