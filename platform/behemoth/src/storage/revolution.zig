//! Behemoth's persistent block volume over the Revolution disk service.
const std = @import("std");
const abi = @import("revolution-abi");
const db = @import("behemoth");
const page = 4096;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const Volume = struct {
    const magic = "DTVK0001";
    const Entry = struct { offset: u64, size: u32 };
    const Head = struct {
        generation: u64 = 0,
        operation: u64 = 0,
        tail: u64 = 2 * page,
        root: db.Hash = @splat(0),
    };

    device: abi.storage.SectorDevice,
    base: u64,
    size: u64,
    allocator: std.mem.Allocator,
    head: Head = .{},
    tail: u64 = 2 * page,
    entries: std.AutoHashMapUnmanaged(db.Hash, Entry) = .empty,

    pub fn recover(self: *Volume) !void {
        if (self.size < 4 * page or self.base % page != 0 or self.size % page != 0) return error.InvalidKVVolume;
        var dirty = false;
        for (0..2) |slot| {
            var bytes: [page]u8 = undefined;
            try self.device.read(self.device.context, self.base + slot * page, &bytes);
            for (bytes) |byte| if (byte != 0) {
                dirty = true;
                break;
            };
            const head = decode(&bytes) orelse continue;
            if (head.generation % 2 != slot or head.tail > self.size) continue;
            if (head.generation > self.head.generation) self.head = head;
        }
        if (dirty and self.head.generation == 0) return error.CorruptKVHead;
        var offset: u64 = 2 * page;
        while (offset < self.head.tail) {
            var header: [page]u8 = undefined;
            try self.device.read(self.device.context, self.base + offset, &header);
            const size = std.mem.readInt(u32, header[32..36], .little);
            if (size < page or size > 1024 * 1024 or !std.math.isPowerOfTwo(size) or
                self.head.tail - offset < page + size) return error.CorruptKVBlock;
            try self.entries.putNoClobber(self.allocator, header[0..32].*, .{ .offset = offset + page, .size = size });
            offset += page + size;
        }
        self.tail = self.head.tail;
    }

    pub fn deinit(self: *Volume) void {
        self.entries.deinit(self.allocator);
    }

    fn decode(bytes: *const [page]u8) ?Head {
        if (!std.mem.eql(u8, bytes[0..8], magic)) return null;
        var digest: db.Hash = undefined;
        Sha256.hash(bytes[0..64], &digest, .{});
        if (!std.mem.eql(u8, &digest, bytes[64..96])) return null;
        const head: Head = .{
            .generation = std.mem.readInt(u64, bytes[8..16], .little),
            .operation = std.mem.readInt(u64, bytes[16..24], .little),
            .tail = std.mem.readInt(u64, bytes[24..32], .little),
            .root = bytes[32..64].*,
        };
        if (head.generation == 0 or head.tail < 2 * page or head.tail % page != 0) return null;
        return head;
    }

    pub fn publish(self: *Volume, snapshot: db.Hash, operation: u64) !void {
        var bytes: [page]u8 = @splat(0);
        const generation = self.head.generation + 1;
        @memcpy(bytes[0..8], magic);
        std.mem.writeInt(u64, bytes[8..16], generation, .little);
        std.mem.writeInt(u64, bytes[16..24], operation, .little);
        std.mem.writeInt(u64, bytes[24..32], self.tail, .little);
        @memcpy(bytes[32..64], &snapshot);
        Sha256.hash(bytes[0..64], bytes[64..96], .{});
        try self.device.write(self.device.context, self.base + (generation % 2) * page, &bytes);
        try self.device.flush(self.device.context);
        self.head = .{ .generation = generation, .operation = operation, .tail = self.tail, .root = snapshot };
    }

    pub fn backing(self: *Volume) db.BlockBacking {
        return .{ .context = self, .read = read, .write_many = write, .flush = flush };
    }

    fn read(context: *anyopaque, allocator: std.mem.Allocator, hash: db.Hash) db.Error!?[]u8 {
        const self: *Volume = @ptrCast(@alignCast(context));
        const entry = self.entries.get(hash) orelse return null;
        const bytes = try allocator.alloc(u8, entry.size);
        errdefer allocator.free(bytes);
        self.device.read(self.device.context, self.base + entry.offset, bytes) catch return error.StorageFailure;
        var digest: db.Hash = undefined;
        Sha256.hash(bytes, &digest, .{});
        if (!std.mem.eql(u8, &hash, &digest)) return error.BadFormat;
        return bytes;
    }

    fn write(context: *anyopaque, blocks: []const []const u8, hashes: []const db.Hash) db.Error!void {
        const self: *Volume = @ptrCast(@alignCast(context));
        for (blocks, hashes) |bytes, hash| {
            if (self.entries.contains(hash)) continue;
            if (self.size - self.tail < page + bytes.len) return error.StorageFailure;
            var header: [page]u8 = @splat(0);
            @memcpy(header[0..32], &hash);
            std.mem.writeInt(u32, header[32..36], @intCast(bytes.len), .little);
            self.device.write(self.device.context, self.base + self.tail + page, bytes) catch return error.StorageFailure;
            self.device.write(self.device.context, self.base + self.tail, &header) catch return error.StorageFailure;
            try self.entries.putNoClobber(self.allocator, hash, .{ .offset = self.tail + page, .size = @intCast(bytes.len) });
            self.tail += page + bytes.len;
        }
    }

    fn flush(context: *anyopaque) db.Error!void {
        const self: *Volume = @ptrCast(@alignCast(context));
        self.device.flush(self.device.context) catch return error.StorageFailure;
    }
};

test "volume accepts only checksummed heads with an aligned tail" {
    const t = std.testing;
    var bytes: [page]u8 = @splat(0);
    @memcpy(bytes[0..8], Volume.magic);
    std.mem.writeInt(u64, bytes[8..16], 1, .little);
    std.mem.writeInt(u64, bytes[24..32], 2 * page, .little);
    Sha256.hash(bytes[0..64], bytes[64..96], .{});
    try t.expectEqual(1, Volume.decode(&bytes).?.generation);
    bytes[32] ^= 1;
    try t.expect(Volume.decode(&bytes) == null);
    bytes[24] += 1;
    Sha256.hash(bytes[0..64], bytes[64..96], .{});
    try t.expect(Volume.decode(&bytes) == null);
}
