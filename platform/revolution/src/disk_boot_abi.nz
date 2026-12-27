const builtin = @import("builtin");
const abi = @import("revolution-abi");

pub const magic = "RVBUDDY1".*;
pub const address: usize = if (builtin.cpu.arch == .x86_64) 0x0400_0000 else 0x4280_0000;
pub const max_images = 16;
pub const mib = 1024 * 1024;
pub const Hash = [32]u8;

pub const Record = extern struct {
    hash: Hash,
    address: u64,
    size: u32,
    kind: enum(u32) { kernel = 1, owner = 2, routine = 3, disk_driver = 4, network_driver = 5, _ },
    member: abi.rutine_set.Member,
    set_id: abi.rutine_set.Id,
    reserved: u16,
};

pub const Options = packed struct(u32) {
    probe_storage: bool = false,
    probe_buddy: bool = false,
    reserved_low: u6 = 0,
    application_heap_mib: u8 = 0,
    reserved_high: u16 = 0,
};

pub const Manifest = extern struct {
    magic: [8]u8,
    entry: u64,
    kernel_end: u64,
    count: u32,
    options: Options,
    records: [max_images]Record,
};

pub const Image = extern struct {
    address: usize = 0,
    size: usize = 0,
    member: abi.rutine_set.Member = .{},
    set_id: abi.rutine_set.Id = 0,
};
pub const Handoff = extern struct {
    magic: [8]u8,
    count: usize,
    images: [max_images]Image,
    disk_driver: Image = .{},
    scratch_lba: u32 = 0,
    acpi_rsdp: u64 = 0,
    options: Options = .{},
    network_driver: Image = .{},
    application_config: [48]u8 = @splat(0),
    application_heap: Image = .{},
};

pub const ProgramEntry = abi.rutine.LegacyEntry;
pub const RoutineImage = abi.rutine_set.Image;

pub const OwnerContext = extern struct {
    routines: [max_images - 1]RoutineImage,
    count: usize,
    cpu_count: u8,
    execution_delegated: bool,
    output: [256]u8,
    report: *const fn ([*]const u8, usize) callconv(.c) void,
};

pub fn mcbMemorySize(image: []const u8) ?usize {
    const std = @import("std");
    if (image.len < 32 or !std.mem.eql(u8, image[0..4], "MCB1")) return null;
    const header = std.mem.readInt(u16, image[6..8], .little);
    const initialized = std.mem.readInt(u32, image[12..16], .little);
    const memory = std.mem.readInt(u32, image[16..20], .little);
    if (header < 32 or initialized == 0 or memory < initialized or memory > 16 * 1024 * 1024 or
        @as(usize, header) + initialized > image.len) return null;
    return @max(image.len, @as(usize, header) + memory);
}

comptime {
    if (@sizeOf(Record) != 56 or @offsetOf(Record, "set_id") != 52 or @offsetOf(Manifest, "records") != 32)
        @compileError("disk manifest wire format changed");
}
