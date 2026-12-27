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

    cache: ?*db.MemoryCache = null,
    device: abi.storage.SectorDevice,
    base: u64,
    size: u64,
    allocator: std.mem.Allocator,
    head: Head = .{},
    tail: u64 = 2 * page,
    entries: std.AutoHashMapUnmanaged(db.Hash, Entry) = .empty,

    uncertain: bool = false,

    /// One volume owner serializes publications. Reopen after an ambiguous write.
    pub fn addressStats(self: *const Volume) struct { count: usize, capacity: usize, slot_bytes: usize } {
        return .{ .count = self.entries.count(), .capacity = self.entries.capacity(), .slot_bytes = @as(usize, self.entries.capacity()) * (@sizeOf(db.Hash) + @sizeOf(Entry)) };
    }

    pub fn catalogHead(self: *Volume) db.CatalogHead {
        return .fromDevice(.{ .context = self, .read = readHead, .publish = publishHead });
    }

    fn readHead(ptr: *anyopaque) db.Error!?db.Hash {
        const self: *Volume = @ptrCast(@alignCast(ptr));
        if (self.uncertain) return error.CommitUncertain;
        return if (self.head.generation == 0) null else self.head.root;
    }

    fn publishHead(ptr: *anyopaque, base: ?db.Hash, root: db.Hash) db.Error!void {
        const self: *Volume = @ptrCast(@alignCast(ptr));
        const current = try readHead(ptr);
        if (!std.meta.eql(current, base)) return error.Conflict;
        if (!self.entries.contains(root) or self.head.generation == std.math.maxInt(u64)) return error.StorageFailure;
        try flush(ptr);
        self.publish(root, self.head.generation + 1) catch {
            self.uncertain = true;
            return error.CommitUncertain;
        };
    }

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
            if (self.entries.contains(header[0..32].*)) return error.CorruptKVBlock;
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
        if (self.cache) |cache| {
            if (cache.getIn(.behemoth, hash, 0)) |hit| {
                if (hit.len != entry.size) return error.BadFormat;
                return try allocator.dupe(u8, hit);
            }
        }
        const bytes = try allocator.alloc(u8, entry.size);
        errdefer allocator.free(bytes);
        self.device.read(self.device.context, self.base + entry.offset, bytes) catch return error.StorageFailure;
        var digest: db.Hash = undefined;
        Sha256.hash(bytes, &digest, .{});
        if (!std.mem.eql(u8, &hash, &digest)) return error.BadFormat;
        if (self.cache) |cache| cache.putIn(.behemoth, hash, bytes, 0, 0) catch {};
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
            const ops = [_]abi.storage.WriteOp{
                .{ .offset = self.base + self.tail + page, .bytes = bytes },
                .{ .offset = self.base + self.tail, .bytes = &header },
            };
            self.device.writeMany(&ops) catch return error.StorageFailure;
            try self.entries.putNoClobber(self.allocator, hash, .{ .offset = self.tail + page, .size = @intCast(bytes.len) });
            if (self.cache) |cache| cache.putVerifiedIn(.behemoth, hash, bytes, 0, 0) catch {};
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

const TestDisk = struct {
    data: []u8,
    dirty: bool = false,
    fault: enum { none, before, torn, after } = .none,

    fn read(ptr: *anyopaque, at: u64, out: []u8) !void {
        const self: *TestDisk = @ptrCast(@alignCast(ptr));
        @memcpy(out, self.data[@intCast(at)..][0..out.len]);
    }
    fn write(ptr: *anyopaque, at: u64, bytes: []const u8) !void {
        const self: *TestDisk = @ptrCast(@alignCast(ptr));
        if (at < 2 * page) {
            if (self.dirty) return error.OutOfOrder;
            if (self.fault == .torn) {
                @memcpy(self.data[@intCast(at)..][0..32], bytes[0..32]);
                return error.Interrupted;
            }
        } else self.dirty = true;
        @memcpy(self.data[@intCast(at)..][0..bytes.len], bytes);
        if (at < 2 * page and self.fault == .after) return error.Interrupted;
    }
    fn flush(ptr: *anyopaque) !void {
        const self: *TestDisk = @ptrCast(@alignCast(ptr));
        if (self.fault == .before) return error.Interrupted;
        self.dirty = false;
    }
    fn volume(self: *TestDisk) Volume {
        return .{ .base = 0, .size = self.data.len, .allocator = std.testing.allocator, .device = .{ .context = self, .read = read, .write = write, .flush = flush } };
    }
};

test "catalog publishes flushed blocks, rejects stale writers and recovers an indexed command exactly once" {
    const t = std.testing;
    const scope = db.Scope{ .tenant = "t", .module = "m", .store = "s" };
    const bytes = try t.allocator.alloc(u8, 4 * 1024 * 1024);
    defer t.allocator.free(bytes);
    for ([_]@FieldType(TestDisk, "fault"){ .none, .before, .torn, .after }) |fault| {
        @memset(bytes, 0);
        var disk = TestDisk{ .data = bytes };
        var count: usize = 0;
        var initial_bytes: usize = 0;
        {
            var volume = disk.volume();
            defer volume.deinit();
            try volume.recover();
            var store = db.Store.initBacked(t.allocator, volume.backing());
            defer store.deinit();
            var cat = try db.Catalog.create(&store, volume.catalogHead());
            var stale = try db.Catalog.open(&store, volume.catalogHead());
            var tx = try cat.begin(scope);
            defer tx.deinit();
            try db.Orders.install(&tx, .{});
            _ = try tx.createKV("ops", .{});
            _ = try tx.commit();
            var other = try stale.begin(scope);
            defer other.deinit();
            try t.expectError(error.Conflict, other.commit());
            count = volume.entries.count();
            initial_bytes = volume.addressStats().slot_bytes;
            var update = try cat.begin(scope);
            defer update.deinit();
            try db.Orders.putBatch(&update, &.{.{ .id = "one", .updated_at = 1, .status = "open" }});
            try db.Orders.grantBatch(&update, &.{.{ .tag = "a", .order_id = "one" }});
            var ops = try update.kv("ops");
            try ops.put("op-1", "one");
            try update.stageKV("ops", ops);
            disk.fault = fault;
            switch (fault) {
                .before => try t.expectError(error.StorageFailure, update.commit()),
                .torn, .after => {
                    try t.expectError(error.CommitUncertain, update.commit());
                    try t.expectError(error.CommitUncertain, cat.view(scope));
                },
                .none => {
                    _ = try update.commit();
                },
            }
        }
        var recovered = disk.volume();
        defer recovered.deinit();
        try recovered.recover();
        var store = db.Store.initBacked(t.allocator, recovered.backing());
        defer store.deinit();
        const catalog = try db.Catalog.open(&store, recovered.catalogHead());
        const view = try catalog.view(scope);
        const committed = fault == .none or fault == .after;
        const receipt = try (try view.kv("ops")).get(t.allocator, "op-1");
        defer if (receipt) |v| t.allocator.free(v);
        try t.expectEqual(committed, receipt != null);
        var result = try db.Orders.listVisible(view, t.allocator, .{ .tags = &.{"a"} });
        defer result.deinit();
        try t.expectEqual(@as(usize, @intFromBool(committed)), result.total_count);
        try t.expectEqual(committed, recovered.entries.count() > count);
        try t.expect(recovered.addressStats().slot_bytes >= initial_bytes);
        try t.expect(recovered.addressStats().slot_bytes >= recovered.addressStats().count * 48);
    }
}

test "one node cache serves verified volume pages privately and falls back after eviction" {
    const t = std.testing;
    var ram = try db.MemoryCache.init(t.allocator, page);
    defer ram.deinit();
    var bytes: [8 * page]u8 = @splat(0);
    var disk = TestDisk{ .data = &bytes };
    var volume = disk.volume();
    defer volume.deinit();
    volume.cache = &ram;
    const block: [page]u8 = @splat(42);
    const hash = db.MemoryCache.computeHash(&block);
    try Volume.write(&volume, &.{&block}, &.{hash});
    try t.expect(ram.getIn(.mosaic, hash, 0) == null);
    const copy = (try Volume.read(&volume, t.allocator, hash)).?;
    defer t.allocator.free(copy);
    try t.expectEqualSlices(u8, &block, copy);
    try t.expectEqual(1, ram.stats().hits);
    try ram.putIn(.mosaic, db.MemoryCache.computeHash("public"), "public", 0, 0);
    try t.expectEqual(1, ram.stats().evictions);
    bytes[3 * page] ^= 1;
    try t.expectError(error.BadFormat, Volume.read(&volume, t.allocator, hash));
}
