const std = @import("std");

pub const page_size: usize = 4096;
pub const macro_size: u64 = 1024 * 1024;
pub const class_count: usize = 9;
pub const hash_len: usize = 32;
pub const magic = "BUDDYBLK";
pub const format_version: u16 = 1;
pub const device_version: u16 = 2;
pub const root_slot_size = 512;
pub const null_ref: u64 = 0;

pub const PageKind = enum(u8) {
    branch = 0,
    leaf = 1,
};

pub const NodeRef = packed struct(u64) {
    slot: u9,
    kind: u1,
    reserved: u2 = 0,
    page: u52,

    pub fn init(page_num: u64, slot: u16, kind: PageKind) !NodeRef {
        if (page_num == 0 or page_num >= (@as(u64, 1) << 52)) return error.InvalidPageNumber;
        if (slot >= 512) return error.InvalidSlot;
        return .{
            .slot = @intCast(slot),
            .kind = @intCast(@backingInt(kind)),
            .reserved = 0,
            .page = @intCast(page_num),
        };
    }

    pub fn raw(self: NodeRef) u64 {
        return @bitCast(self);
    }

    pub fn fromRaw(raw_value: u64) NodeRef {
        return @bitCast(raw_value);
    }

    pub fn pageOffset(self: NodeRef) u64 {
        return @as(u64, self.page) << 12;
    }

    pub fn pageKind(self: NodeRef) PageKind {
        return @fromBackingInt(@intCast(self.kind));
    }
};

pub const DataRef = packed struct(u64) {
    size_class: u4,
    flags: u8 = 0,
    page: u52,

    pub fn init(byte_offset: u64, class: u4) !DataRef {
        if ((byte_offset & (page_size - 1)) != 0) return error.UnalignedDataOffset;
        const page_num = byte_offset >> 12;
        if (page_num == 0 or page_num >= (@as(u64, 1) << 52)) return error.InvalidPageNumber;
        return .{ .size_class = class, .flags = 0, .page = @intCast(page_num) };
    }

    pub fn raw(self: DataRef) u64 {
        return @bitCast(self);
    }

    pub fn fromRaw(raw_value: u64) DataRef {
        return @bitCast(raw_value);
    }

    pub fn offset(self: DataRef) u64 {
        return @as(u64, self.page) << 12;
    }
};

pub const ContainerHeader = extern struct {
    magic_bytes: [8]u8,
    version: u16,
    header_bytes: u16,
    flags: u32,
    root_ref: u64,
    managed_bytes: u64,
    generation: u64,
    checksum: u32,
    reserved: [20]u8,

    pub fn seal(self: *ContainerHeader) void {
        self.checksum = 0;
        self.checksum = std.hash.Crc32.hash(std.mem.asBytes(self));
    }

    fn valid(self: ContainerHeader, version: u16) bool {
        if (!std.mem.eql(u8, &self.magic_bytes, magic) or self.version != version or
            self.header_bytes != @sizeOf(ContainerHeader) or self.managed_bytes < macro_size or
            self.managed_bytes % macro_size != 0) return false;
        if (version == format_version) return true;
        var sealed = self;
        sealed.seal();
        return self.checksum == sealed.checksum;
    }
};

pub const DeviceRoot = struct {
    header: ContainerHeader,
    slot: u1,
};

pub fn deviceRoot(page: *const [page_size]u8, size: u64) !?DeviceRoot {
    var a: ContainerHeader = undefined;
    var b: ContainerHeader = undefined;
    @memcpy(std.mem.asBytes(&a), page[0..@sizeOf(ContainerHeader)]);
    @memcpy(std.mem.asBytes(&b), page[root_slot_size..][0..@sizeOf(ContainerHeader)]);
    const a_valid = a.valid(device_version);
    const b_valid = b.valid(device_version);
    const root: DeviceRoot = if (b_valid and (!a_valid or b.generation > a.generation))
        .{ .header = b, .slot = 1 }
    else if (a_valid or a.valid(format_version))
        .{ .header = a, .slot = 0 }
    else {
        // The first commit uses slot 1. If it tore, slot 0 is still empty.
        if (std.mem.allEqual(u8, page[0..root_slot_size], 0) and
            std.mem.allEqual(u8, page[2 * root_slot_size ..], 0)) return null;
        return error.InvalidFormat;
    };
    if (root.header.managed_bytes > size) return error.InvalidManagedSize;
    return root;
}

pub const PageHeader = extern struct {
    checksum: u32,
    entry_count: u16,
    kind: u8,
    flags: u8,
    next_page: u64,
};

pub const BranchPage = extern struct {
    header: PageHeader,
    child0: [240]u64,
    child1: [240]u64,
    bit_index: [240]u8,
};

pub const LeafPage = extern struct {
    header: PageHeader,
    data: [340]u64,
    payload_len: [340]u32,
};

comptime {
    std.debug.assert(@sizeOf(NodeRef) == 8);
    std.debug.assert(@sizeOf(DataRef) == 8);
    std.debug.assert(@sizeOf(ContainerHeader) == 64);
    std.debug.assert(@sizeOf(PageHeader) == 16);
    std.debug.assert(@sizeOf(BranchPage) == page_size);
    std.debug.assert(@sizeOf(LeafPage) == page_size);
}

pub fn classSize(class: u4) !u64 {
    if (class > 8) return error.InvalidSizeClass;
    return @as(u64, 4096) << class;
}

pub fn classForLength(len: usize) !u4 {
    if (len < page_size or len > macro_size) return error.InvalidBlockSize;
    var size: u64 = 4096;
    var class: u4 = 0;
    while (size < len and class < 8) : (class += 1) size <<= 1;
    if (size != len) return error.InvalidBlockSize;
    return class;
}

pub fn hash(bytes: []const u8) [hash_len]u8 {
    const root = @import("root");
    if (@hasDecl(root, "revolutionBlockHash")) return root.revolutionBlockHash(bytes);
    var digest: [hash_len]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return digest;
}

pub fn bitAt(digest: [hash_len]u8, bit_index: u8) u1 {
    const byte_index = bit_index / 8;
    const shift: u3 = @intCast(7 - (bit_index % 8));
    return @truncate((digest[byte_index] >> shift) & 1);
}

test "fixed on-disk layouts" {
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(NodeRef));
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(DataRef));
    try std.testing.expectEqual(@as(usize, 64), @sizeOf(ContainerHeader));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(PageHeader));
    try std.testing.expectEqual(@as(usize, 4096), @sizeOf(BranchPage));
    try std.testing.expectEqual(@as(usize, 4096), @sizeOf(LeafPage));
}
