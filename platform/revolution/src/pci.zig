const std = @import("std");

pub const Region = struct {
    base: u64,
    segment: u16,
    first_bus: u8,
    last_bus: u8,
};

pub const Device = struct {
    region: Region,
    bus: u8,
    slot: u5,
    function: u3,
    vendor: u16,
    id: u16,
    class: u8,
    subclass: u8,
    prog_if: u8,

    pub fn read32(self: Device, offset: u16) ?u32 {
        return configRead(self.region, self.bus, self.slot, self.function, offset);
    }

    pub fn write32(self: Device, offset: u16, value: u32) bool {
        return configWrite(self.region, self.bus, self.slot, self.function, offset, value);
    }

    pub fn bar(self: Device, index: u3) ?u64 {
        const offset: u16 = 0x10 + @as(u16, index) * 4;
        const low = self.read32(offset) orelse return null;
        if (low == 0 or low == 0xffff_ffff) return null;
        if (low & 1 != 0) return low & 0xffff_fffc;
        const kind = (low >> 1) & 3;
        if (kind == 2) {
            const high = self.read32(offset + 4) orelse return null;
            return (@as(u64, high) << 32) | (low & 0xffff_fff0);
        }
        return low & 0xffff_fff0;
    }

    pub fn enableMemoryAndBusMaster(self: Device) bool {
        const command = self.read32(0x04) orelse return false;
        return self.write32(0x04, (command & 0xffff) | 0x0006);
    }
};

pub const Host = struct {
    regions: [8]Region,
    count: usize,

    pub fn open() ?Host {
        return openWithRsdp(0);
    }

    pub fn openWithRsdp(address: u64) ?Host {
        const rsdp = if (address == 0) findRsdp() orelse return null else blk: {
            if (address > std.math.maxInt(usize)) return null;
            const candidate: usize = @intCast(address);
            if (!validRsdp(candidate)) return null;
            break :blk candidate;
        };
        const revision = read8(rsdp + 15);
        var root_address: u64 = read32(rsdp + 16);
        var entry_size: usize = 4;
        if (revision >= 2) {
            const xsdt_address = read64(rsdp + 24);
            if (xsdt_address != 0) {
                root_address = xsdt_address;
                entry_size = 8;
            }
        }
        if (root_address == 0 or root_address > std.math.maxInt(usize)) return null;
        const root = @as(usize, @intCast(root_address));
        const root_length = read32(root + 4);
        if (root_length < 36 or root_length > 1024 * 1024 or !checksum(root, root_length)) return null;
        const is_xsdt = entry_size == 8;
        if ((is_xsdt and !signature(root, "XSDT")) or (!is_xsdt and !signature(root, "RSDT"))) return null;
        if ((root_length - 36) % entry_size != 0) return null;

        const entries: [*]const u8 = @ptrFromInt(root + 36);
        for (0..(root_length - 36) / entry_size) |index| {
            const table_address: u64 = if (entry_size == 8) read64(@intFromPtr(entries) + index * 8) else read32(@intFromPtr(entries) + index * 4);
            if (table_address == 0 or table_address > std.math.maxInt(usize)) continue;
            const table: usize = @intCast(table_address);
            if (!signature(table, "MCFG")) continue;
            const length = read32(table + 4);
            if (length < 44 or length > 1024 * 1024 or (length - 44) % 16 != 0 or !checksum(table, length)) return null;
            var host = Host{ .regions = undefined, .count = @min((length - 44) / 16, 8) };
            for (0..host.count) |region_index| {
                const offset = table + 44 + region_index * 16;
                host.regions[region_index] = .{
                    .base = read64(offset),
                    .segment = read16(offset + 8),
                    .first_bus = read8(offset + 10),
                    .last_bus = read8(offset + 11),
                };
            }
            return host;
        }
        return null;
    }

    pub fn findClass(self: Host, class: u8, subclass: ?u8) ?Device {
        return self.findClassAt(class, subclass, 0);
    }

    pub fn findClassAt(self: Host, class: u8, subclass: ?u8, match_index: usize) ?Device {
        var matches: usize = 0;
        for (self.regions[0..self.count]) |region| {
            var bus_value: u16 = region.first_bus;
            while (bus_value <= region.last_bus) : (bus_value += 1) {
                const bus: u8 = @intCast(bus_value);
                for (0..32) |slot_index| {
                    const slot: u5 = @intCast(slot_index);
                    const first = configRead(region, bus, slot, 0, 0) orelse continue;
                    if (@as(u16, @truncate(first)) == 0xffff) continue;
                    const header = configRead(region, bus, slot, 0, 0x0c) orelse continue;
                    const function_count: usize = if (header >> 23 & 1 != 0) 8 else 1;
                    for (0..function_count) |function_index| {
                        const function: u3 = @intCast(function_index);
                        const id = if (function == 0) first else configRead(region, bus, slot, function, 0) orelse continue;
                        const vendor: u16 = @truncate(id);
                        if (vendor == 0xffff) continue;
                        const class_reg = configRead(region, bus, slot, function, 8) orelse continue;
                        const found_class: u8 = @truncate(class_reg >> 24);
                        const found_subclass: u8 = @truncate(class_reg >> 16);
                        if (found_class != class or (subclass != null and found_subclass != subclass.?)) continue;
                        if (matches != match_index) {
                            matches += 1;
                            continue;
                        }
                        return .{
                            .region = region,
                            .bus = bus,
                            .slot = slot,
                            .function = function,
                            .vendor = vendor,
                            .id = @truncate(id >> 16),
                            .class = found_class,
                            .subclass = found_subclass,
                            .prog_if = @truncate(class_reg >> 8),
                        };
                    }
                }
            }
        }
        return null;
    }
};

fn configRead(region: Region, bus: u8, slot: u5, function: u3, offset: u16) ?u32 {
    if (bus < region.first_bus or bus > region.last_bus or offset >= 4096 or offset & 3 != 0) return null;
    const address = region.base + (@as(u64, bus - region.first_bus) << 20) + (@as(u64, slot) << 15) + (@as(u64, function) << 12) + offset;
    if (address + 4 > std.math.maxInt(usize)) return null;
    return @as(*volatile const u32, @ptrFromInt(@as(usize, @intCast(address)))).*;
}

fn configWrite(region: Region, bus: u8, slot: u5, function: u3, offset: u16, value: u32) bool {
    if (bus < region.first_bus or bus > region.last_bus or offset >= 4096 or offset & 3 != 0) return false;
    const address = region.base + (@as(u64, bus - region.first_bus) << 20) + (@as(u64, slot) << 15) + (@as(u64, function) << 12) + offset;
    if (address + 4 > std.math.maxInt(usize)) return false;
    @as(*volatile u32, @ptrFromInt(@as(usize, @intCast(address)))).* = value;
    return true;
}

fn findRsdp() ?usize {
    const ebda = @as(usize, read16(0x40e)) << 4;
    if (ebda >= 0x80000 and ebda < 0xa0000) {
        if (scanRsdp(ebda, @min(ebda + 1024, 0xa0000))) |found| return found;
    }
    return scanRsdp(0x000e_0000, 0x0010_0000);
}

fn scanRsdp(start: usize, end: usize) ?usize {
    var address = std.mem.alignForward(usize, start, 16);
    while (address + 20 <= end) : (address += 16) {
        if (!validRsdp(address) or address + 36 > end) continue;
        return address;
    }
    return null;
}

fn validRsdp(address: usize) bool {
    if (!signature(address, "RSD PTR ") or !checksum(address, 20)) return false;
    if (read8(address + 15) < 2) return true;
    const length = read32(address + 20);
    return length >= 36 and length <= 4096 and checksum(address, length);
}

fn signature(address: usize, expected: []const u8) bool {
    return std.mem.eql(u8, @as([*]const u8, @ptrFromInt(address))[0..expected.len], expected);
}

fn checksum(address: usize, length: usize) bool {
    var sum: u8 = 0;
    const bytes: [*]const u8 = @ptrFromInt(address);
    for (bytes[0..length]) |byte| sum +%= byte;
    return sum == 0;
}

fn read8(address: usize) u8 {
    return @as(*volatile const u8, @ptrFromInt(address)).*;
}
fn read16(address: usize) u16 {
    return @as(*volatile const u16, @ptrFromInt(address)).*;
}
fn read32(address: usize) u32 {
    return @as(*volatile const u32, @ptrFromInt(address)).*;
}
fn read64(address: usize) u64 {
    return @as(*volatile const u64, @ptrFromInt(address)).*;
}
