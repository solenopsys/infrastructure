//! Content-addressed blocks on the Revolution sector device.
const std = @import("std");
const SectorDevice = @import("revolution-abi").storage.SectorDevice;

pub const block_size = 4096;
pub const Hash = [32]u8;
pub const Block = [block_size]u8;
const security = @import("rutineset").security;

pub fn digest(bytes: *const Block) Hash {
    return security.hash(bytes);
}

pub fn valid(hash: Hash, bytes: *const Block) bool {
    return std.mem.eql(u8, &hash, &digest(bytes));
}

pub const Store = struct {
    device: SectorDevice,
    base: u64,
    size: u64,

    // Retain the signature of existing on-disk stores.
    const magic = "MOSAIC01";
    const header_size = 512;
    const stride = header_size + block_size;
    const Slot = struct { offset: u64, present: bool };

    fn find(self: Store, hash: Hash) !Slot {
        const count = self.size / stride;
        if (count == 0) return error.NoSpace;
        const start = std.mem.readInt(u64, hash[0..8], .little) % count;
        var header: [header_size]u8 = undefined;
        for (0..count) |probe| {
            const offset = self.base + ((start + probe) % count) * stride;
            try self.device.read(self.device.context, offset, &header);
            if (std.mem.allEqual(u8, &header, 0)) return .{ .offset = offset, .present = false };
            if (std.mem.eql(u8, header[0..magic.len], magic) and
                std.mem.eql(u8, header[magic.len..][0..hash.len], &hash))
                return .{ .offset = offset, .present = true };
        }
        return error.NoSpace;
    }

    pub fn putProtected(self: Store, protection: security.Protection, data: *const [4016]u8, nonce: [12]u8) !Hash {
        var page: Block = undefined;
        const id = protection.seal(&page, data, nonce);
        try self.put(id, &page);
        return id;
    }

    pub fn getProtected(self: Store, protection: security.Protection, id: Hash, data: *[4016]u8) !void {
        var page: Block = undefined;
        try self.get(id, &page);
        try protection.open(data, &page, id);
    }

    pub fn get(self: Store, hash: Hash, bytes: *Block) !void {
        const slot = try self.find(hash);
        if (!slot.present) return error.NotFound;
        try self.device.read(self.device.context, slot.offset + header_size, bytes);
        if (!valid(hash, bytes)) return error.CorruptBlock;
    }

    pub fn put(self: Store, hash: Hash, bytes: *const Block) !void {
        if (!valid(hash, bytes)) return error.InvalidHash;
        const slot = try self.find(hash);
        if (slot.present) {
            var existing: Block = undefined;
            try self.device.read(self.device.context, slot.offset + header_size, &existing);
            // Flush again before acknowledging a retry of an interrupted write.
            if (!valid(hash, &existing))
                try self.device.write(self.device.context, slot.offset + header_size, bytes);
            try self.device.flush(self.device.context);
            return;
        }
        try self.device.write(self.device.context, slot.offset + header_size, bytes);
        try self.device.flush(self.device.context);
        var header: [header_size]u8 = @splat(0);
        @memcpy(header[0..magic.len], magic);
        @memcpy(header[magic.len..][0..hash.len], &hash);
        try self.device.write(self.device.context, slot.offset, &header);
        try self.device.flush(self.device.context);
    }
};
