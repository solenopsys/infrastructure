const hal = @import("hal");
const std = @import("std");

const MultibootTag = extern struct { kind: u32, size: u32 };
const AcpiHeader = extern struct {
    signature: [4]u8,
    length: u32,
};

const McfgRegion = struct {
    base: u64,
    segment: u16,
    first_bus: u8,
    last_bus: u8,
};

fn bytesAt(address: usize, length: usize) []const u8 {
    return @as([*]const u8, @ptrFromInt(address))[0..length];
}

fn readU8(address: usize) u8 {
    return @as(*volatile const u8, @ptrFromInt(address)).*;
}

fn readU16(bytes: []const u8, offset: usize) u16 {
    return std.mem.readInt(u16, bytes[offset..][0..2], .little);
}

fn readU32(bytes: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, bytes[offset..][0..4], .little);
}

fn readU64(bytes: []const u8, offset: usize) u64 {
    return std.mem.readInt(u64, bytes[offset..][0..8], .little);
}

fn validChecksum(bytes: []const u8) bool {
    var sum: u8 = 0;
    for (bytes) |byte| sum +%= byte;
    return sum == 0;
}

fn validRsdpAt(address: usize, available: usize) bool {
    if (available < 20) return false;
    const first = bytesAt(address, 20);
    if (!std.mem.eql(u8, first[0..8], "RSD PTR ") or !validChecksum(first)) return false;
    if (first[15] < 2) return true;
    if (available < 36) return false;
    const length = readU32(bytesAt(address, 36), 20);
    return length >= 36 and length <= available and validChecksum(bytesAt(address, length));
}

fn scanRsdp(start: usize, end: usize) ?usize {
    var address = std.mem.alignForward(usize, start, 16);
    while (address + 36 <= end) : (address += 16) {
        if (validRsdpAt(address, end - address)) return address;
    }
    return null;
}

fn findRsdp(multiboot_info: usize) ?usize {
    if (multiboot_info != 0) {
        const total_size = readU32(bytesAt(multiboot_info, 8), 0);
        if (total_size >= 16 and total_size <= 1024 * 1024) {
            const end = multiboot_info + total_size;
            var cursor = std.mem.alignForward(usize, multiboot_info + 8, 8);
            while (cursor + @sizeOf(MultibootTag) <= end) {
                const tag: *const MultibootTag = @ptrFromInt(cursor);
                if (tag.size < @sizeOf(MultibootTag) or cursor + tag.size > end) break;
                if (tag.kind == 15 and tag.size >= 8 + 36 and validRsdpAt(cursor + 8, tag.size - 8)) {
                    return cursor + 8;
                } else if (tag.kind == 14 and tag.size >= 8 + 20 and validRsdpAt(cursor + 8, tag.size - 8)) {
                    return cursor + 8;
                }
                if (tag.kind == 0) break;
                cursor = std.mem.alignForward(usize, cursor + tag.size, 8);
            }
        }
    }
    // ACPI 2.x allows an x86 BIOS booting without a Multiboot ACPI tag to find
    // RSDP in the EBDA (first KiB) or the BIOS area using 16-byte alignment.
    const ebda_segment = readU16(bytesAt(0x40e, 2), 0);
    const ebda = @as(usize, ebda_segment) << 4;
    if (ebda >= 0x80000 and ebda < 0xa0000) {
        if (scanRsdp(ebda, @min(ebda + 1024, 0xa0000))) |rsdp| return rsdp;
    }
    return scanRsdp(0x000e_0000, 0x0010_0000);
}

fn findMcfg(multiboot_info: usize, regions: *[8]McfgRegion) usize {
    const rsdp_address = findRsdp(multiboot_info) orelse return 0;
    const rsdp = bytesAt(rsdp_address, 36);
    const revision = rsdp[15];
    var root_address: u64 = 0;
    var entry_size: usize = 4;
    if (revision >= 2) {
        root_address = readU64(rsdp, 24);
        entry_size = 8;
    }
    if (root_address == 0) root_address = readU32(rsdp, 16);
    if (root_address == 0 or root_address > std.math.maxInt(usize)) return 0;

    const root_header = bytesAt(@intCast(root_address), @sizeOf(AcpiHeader));
    const root_length = readU32(root_header, 4);
    if (root_length < 36 or root_length > 1024 * 1024) return 0;
    const root = bytesAt(@intCast(root_address), root_length);
    if (!validChecksum(root)) return 0;
    const signature = root[0..4];
    const valid_root = if (entry_size == 8)
        std.mem.eql(u8, signature, "XSDT")
    else
        std.mem.eql(u8, signature, "RSDT");
    if (!valid_root or (root_length - 36) % entry_size != 0) return 0;

    const entries = root[36..];
    for (0..entries.len / entry_size) |index| {
        const table_address: u64 = if (entry_size == 8) readU64(entries, index * entry_size) else readU32(entries, index * entry_size);
        if (table_address == 0 or table_address > std.math.maxInt(usize)) continue;
        const header = bytesAt(@intCast(table_address), 36);
        if (!std.mem.eql(u8, header[0..4], "MCFG")) continue;
        const length = readU32(header, 4);
        if (length < 44 or length > 1024 * 1024 or (length - 44) % 16 != 0) return 0;
        const table = bytesAt(@intCast(table_address), length);
        if (!validChecksum(table)) return 0;
        const region_count = @min((length - 44) / 16, regions.len);
        for (0..region_count) |region_index| {
            const offset = 44 + region_index * 16;
            regions[region_index] = .{
                .base = readU64(table, offset),
                .segment = readU16(table, offset + 8),
                .first_bus = table[offset + 10],
                .last_bus = table[offset + 11],
            };
        }
        return region_count;
    }
    return 0;
}

fn readConfig(region: McfgRegion, bus: u8, device: u5, function: u3, offset: u16) ?u32 {
    const bus_delta = @as(u64, bus - region.first_bus) << 20;
    const address = region.base + bus_delta + (@as(u64, device) << 15) + (@as(u64, function) << 12) + offset;
    if (address > std.math.maxInt(usize) or address + 4 > std.math.maxInt(usize)) return null;
    return @as(*volatile const u32, @ptrFromInt(@as(usize, @intCast(address)))).*;
}

fn printHex16(value: u16) void {
    const digits = "0123456789abcdef";
    hal.print(&.{ digits[(value >> 12) & 0xf], digits[(value >> 8) & 0xf], digits[(value >> 4) & 0xf], digits[value & 0xf] });
}

fn printHex8(value: u8) void {
    const digits = "0123456789abcdef";
    hal.print(&.{ digits[value >> 4], digits[value & 0x0f] });
}

fn printHex4(value: u4) void {
    hal.print(&.{"0123456789abcdef"[value]});
}

fn printHex32(value: u32) void {
    printHex16(@truncate(value >> 16));
    printHex16(@truncate(value));
}

fn printHex64(value: u64) void {
    printHex32(@truncate(value >> 32));
    printHex32(@truncate(value));
}

pub fn run(multiboot_info: usize) void {
    var regions: [8]McfgRegion = undefined;
    const region_count = findMcfg(multiboot_info, &regions);
    if (region_count == 0) {
        hal.print("[pci] ACPI MCFG unavailable\r\n[pci] Q35 PCIe ENUMERATION FAIL\r\n");
        outDebugExit(false);
    }
    hal.print("[pci] ACPI MCFG regions=");
    printHex4(@intCast(region_count));
    hal.print("\r\n");

    var nvme_found = false;
    var network_found = false;
    var device_count: usize = 0;
    for (regions[0..region_count]) |region| {
        for (region.first_bus..@as(u16, region.last_bus) + 1) |bus_index| {
            const bus: u8 = @intCast(bus_index);
            for (0..32) |device_index| {
                const device: u5 = @intCast(device_index);
                const first_id = readConfig(region, bus, device, 0, 0) orelse continue;
                if (@as(u16, @truncate(first_id)) == 0xffff) continue;
                const header = readConfig(region, bus, device, 0, 0x0c) orelse continue;
                const functions: usize = if ((header >> 23) & 1 != 0) 8 else 1;
                for (0..functions) |function_index| {
                    const function: u3 = @intCast(function_index);
                    const id = if (function == 0) first_id else readConfig(region, bus, device, function, 0) orelse continue;
                    const vendor: u16 = @truncate(id);
                    if (vendor == 0xffff) continue;
                    const device_id: u16 = @truncate(id >> 16);
                    const class_reg = readConfig(region, bus, device, function, 8) orelse continue;
                    const class_code: u8 = @truncate(class_reg >> 24);
                    const subclass: u8 = @truncate(class_reg >> 16);
                    const bar0 = readConfig(region, bus, device, function, 0x10) orelse 0;
                    const bar_high = if (bar0 & 6 == 4) readConfig(region, bus, device, function, 0x14) orelse 0 else 0;
                    const bar_address: u64 = if (bar0 & 1 != 0)
                        bar0 & 0xffff_fffc
                    else
                        (@as(u64, bar_high) << 32) | (bar0 & 0xffff_fff0);

                    hal.print("[pci] ");
                    printHex8(bus);
                    hal.print(":");
                    printHex8(@intCast(device_index));
                    hal.print(".");
                    printHex4(@intCast(function_index));
                    hal.print(" seg=");
                    printHex16(region.segment);
                    hal.print(" id=");
                    printHex16(vendor);
                    hal.print(":");
                    printHex16(device_id);
                    hal.print(" class=");
                    printHex8(class_code);
                    hal.print(":");
                    printHex8(subclass);
                    hal.print(" bar0=");
                    hal.print(if (bar0 & 1 != 0) "io:" else "mmio:");
                    printHex64(bar_address);
                    hal.print("\r\n");

                    device_count += 1;
                    if (class_code == 0x01 and subclass == 0x08) nvme_found = true;
                    if (class_code == 0x02) network_found = true;
                }
            }
        }
    }
    hal.print("[pci] endpoints=");
    printHex16(@intCast(@min(device_count, std.math.maxInt(u16))));
    hal.print(" nvme=");
    hal.print(if (nvme_found) "1" else "0");
    hal.print(" network=");
    hal.print(if (network_found) "1" else "0");
    hal.print("\r\n");
    if (nvme_found and network_found) {
        hal.print("[pci] Q35 PCIe ENUMERATION PASS\r\n");
        const nvme_status = @import("nvme").probeStatus();
        if (nvme_status == 0) {
            hal.print("[nvme] IDENTIFY READ WRITE FLUSH VERIFY PASS\r\n");
            outDebugExit(true);
        }
        hal.print("[nvme] status=");
        printHex32(nvme_status);
        hal.print("\r\n");
        hal.print("[nvme] IDENTIFY READ WRITE FLUSH VERIFY FAIL\r\n");
        outDebugExit(false);
    }
    hal.print("[pci] Q35 PCIe ENUMERATION FAIL\r\n");
    outDebugExit(false);
}

fn outDebugExit(passed: bool) noreturn {
    asm volatile ("outl %eax, %dx"
        :
        : [port] "{dx}" (@as(u16, 0x00f4)),
          [value] "{eax}" (@as(u32, if (passed) 0x10 else 0x11)),
    );
    while (true) hal.cpuRelax();
}
