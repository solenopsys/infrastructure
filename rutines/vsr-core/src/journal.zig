//! Bounded ring WAL with alternating checkpoint superblocks.
//! Sectors 0 and 1 store alternating CRC-protected checkpoints (cluster identity,
//! term, vote, commit, compaction base, and live ring tail). Remaining sectors
//! form a ring buffer of protocol records.
const std = @import("std");
const Device = @import("root.zig").Device;

// A fixed record spans multiple device sectors so application commands can
// carry the 12 KiB configuration values used by Detonation.
pub const sector_size = 16 * 1024;
pub const payload_max = sector_size - 32;
pub const checkpoint_sectors = 2;
const record_magic = "VSRJNL02";
const checkpoint_magic = "VSRCHK01";

pub const Checkpoint = struct {
    generation: u64 = 0,
    cluster: u128 = 0,
    member_count: u8 = 0,
    member_index: u8 = 0,
    vote: ?u8 = null,
    term: u64 = 0,
    commit: u64 = 0,
    base_index: u64 = 0,
    base_term: u64 = 0,
    tail_record: u64 = 1,
};

pub const Record = struct {
    index: u64,
    term: u64,
    payload: []const u8,
};

pub const Journal = struct {
    device: Device,
    size: u64,
    capacity: u64,
    checkpoint: Checkpoint,
    /// Highest valid WAL record index currently in the ring (0 if none).
    head: u64,
    failed: bool = false,
    scratch: [sector_size]u8 = undefined,

    /// Opens a formatted or zeroed region.
    /// - Two alternating checkpoint sectors protect metadata across power cuts.
    /// - A torn write strictly at the uncommitted tail (no valid record after it)
    ///   is discarded on recovery because it was never flushed or acknowledged.
    /// - Corruption in the middle of the live ring fails closed with InvalidJournal.
    pub fn open(device: Device, size: u64) !Journal {
        if (size % sector_size != 0 or size / sector_size < checkpoint_sectors + 2) return error.InvalidSize;
        const capacity = size / sector_size - checkpoint_sectors;

        var sector: [sector_size]u8 = undefined;
        var best: ?Checkpoint = null;
        var any_non_zero = false;

        for (0..checkpoint_sectors) |slot| {
            try device.read(device.context, slot * sector_size, &sector);
            if (std.mem.allEqual(u8, &sector, 0)) continue;
            any_non_zero = true;
            if (decodeCheckpoint(&sector)) |cp| {
                if (best == null or cp.generation > best.?.generation) best = cp;
            } else |_| {}
        }

        if (best == null) {
            if (any_non_zero) return error.InvalidJournal;
            // Verify ring is also zeroed on an unformatted region.
            var s: u64 = 0;
            while (s < capacity) : (s += 1) {
                try device.read(device.context, (checkpoint_sectors + s) * sector_size, &sector);
                if (!std.mem.allEqual(u8, &sector, 0)) return error.InvalidJournal;
            }
            return .{
                .device = device,
                .size = size,
                .capacity = capacity,
                .checkpoint = .{},
                .head = 0,
            };
        }

        const cp = best.?;
        if (cp.tail_record == 0) return error.InvalidJournal;

        var head: u64 = cp.tail_record - 1;
        var torn_at: ?u64 = null;
        var stepped: u64 = 0;
        while (stepped < capacity) : (stepped += 1) {
            const expected = cp.tail_record + stepped;
            const slot = (expected - 1) % capacity;
            try device.read(device.context, (checkpoint_sectors + slot) * sector_size, &sector);
            if (std.mem.allEqual(u8, &sector, 0)) break;
            const rec = decodeRecord(&sector) catch {
                torn_at = expected;
                break;
            };
            if (rec.index < expected) break;
            if (rec.index != expected) return error.InvalidJournal;
            head = expected;
        }

        // Verify no valid record with index > head exists in the remaining slots
        // (which would indicate middle corruption rather than a torn tail).
        var check = stepped + 1;
        while (check < capacity) : (check += 1) {
            const probe = cp.tail_record + check;
            const slot = (probe - 1) % capacity;
            try device.read(device.context, (checkpoint_sectors + slot) * sector_size, &sector);
            if (std.mem.allEqual(u8, &sector, 0)) continue;
            if (decodeRecord(&sector)) |rec| {
                if (rec.index >= probe) return error.InvalidJournal;
            } else |_| {
                // Another corrupt sector when we already saw a torn sector or gap.
                if (torn_at != null) return error.InvalidJournal;
            }
        }

        // If a torn sector was found strictly at the tail, clear it so future reads/opens are clean.
        if (torn_at) |bad_index| {
            @memset(&sector, 0);
            const slot = (bad_index - 1) % capacity;
            try device.write(device.context, (checkpoint_sectors + slot) * sector_size, &sector);
            try device.flush(device.context);
        }

        return .{
            .device = device,
            .size = size,
            .capacity = capacity,
            .checkpoint = cp,
            .head = head,
        };
    }

    /// Format a fresh region without scanning sectors whose contents are undefined.
    /// A zero record at the ring head makes the first reopen stop before stale tail data.
    pub fn format(device: Device, size: u64) !Journal {
        if (size % sector_size != 0 or size / sector_size < checkpoint_sectors + 2) return error.InvalidSize;
        const capacity = size / sector_size - checkpoint_sectors;
        var zero: [sector_size]u8 = @splat(0);
        try device.write(device.context, checkpoint_sectors * sector_size, &zero);
        try device.flush(device.context);
        return .{
            .device = device,
            .size = size,
            .capacity = capacity,
            .checkpoint = .{},
            .head = 0,
        };
    }

    pub fn isFormatted(self: *const Journal) bool {
        return self.checkpoint.generation > 0;
    }

    pub fn liveCount(self: *const Journal) u64 {
        if (self.head < self.checkpoint.tail_record) return 0;
        return self.head - self.checkpoint.tail_record + 1;
    }

    pub fn writeCheckpoint(self: *Journal, next: Checkpoint) !void {
        if (self.failed) return error.JournalNeedsRecovery;
        if (next.tail_record == 0 or next.tail_record > self.head + 1) return error.InvalidRecord;
        var cp = next;
        cp.generation = self.checkpoint.generation + 1;
        const sector = &self.scratch;
        encodeCheckpoint(cp, sector);
        const slot = cp.generation % checkpoint_sectors;
        self.device.write(self.device.context, slot * sector_size, sector) catch |err| {
            self.failed = true;
            return err;
        };
        self.device.flush(self.device.context) catch |err| {
            self.failed = true;
            return err;
        };
        self.checkpoint = cp;
    }

    pub fn append(self: *Journal, term: u64, payload: []const u8) !u64 {
        if (self.failed) return error.JournalNeedsRecovery;
        if (!self.isFormatted()) return error.UnformattedReplica;
        if (term == 0 or payload.len > payload_max) return error.InvalidRecord;
        if (self.liveCount() >= self.capacity) return error.JournalFull;

        const next_index = self.head + 1;
        const slot = (next_index - 1) % self.capacity;
        const sector = &self.scratch;
        @memset(sector, 0);
        @memcpy(sector[0..8], record_magic);
        std.mem.writeInt(u64, sector[8..16], next_index, .little);
        std.mem.writeInt(u64, sector[16..24], term, .little);
        std.mem.writeInt(u32, sector[24..28], @intCast(payload.len), .little);
        @memcpy(sector[32..][0..payload.len], payload);
        std.mem.writeInt(u32, sector[28..32], checksum(sector), .little);

        self.device.write(self.device.context, (checkpoint_sectors + slot) * sector_size, sector) catch |err| {
            self.failed = true;
            return err;
        };
        self.device.flush(self.device.context) catch |err| {
            self.failed = true;
            return err;
        };
        self.head = next_index;
        return self.head;
    }

    /// The returned payload borrows `buffer`.
    pub fn read(self: *const Journal, index: u64, buffer: *[sector_size]u8) !Record {
        if (index < self.checkpoint.tail_record or index > self.head) return error.InvalidIndex;
        const slot = (index - 1) % self.capacity;
        try self.device.read(self.device.context, (checkpoint_sectors + slot) * sector_size, buffer);
        const record = try decodeRecord(buffer);
        if (record.index != index) return error.InvalidJournal;
        return record;
    }
};

fn checksum(sector: *const [sector_size]u8) u32 {
    var crc = std.hash.Crc32.init();
    crc.update(sector[0..28]);
    crc.update(sector[32..]);
    return crc.final();
}

fn encodeCheckpoint(cp: Checkpoint, sector: *[sector_size]u8) void {
    @memset(sector, 0);
    @memcpy(sector[0..8], checkpoint_magic);
    std.mem.writeInt(u64, sector[8..16], cp.generation, .little);
    std.mem.writeInt(u128, sector[32..48], cp.cluster, .little);
    sector[48] = cp.member_count;
    sector[49] = cp.member_index;
    sector[50] = cp.vote orelse 3;
    std.mem.writeInt(u64, sector[56..64], cp.term, .little);
    std.mem.writeInt(u64, sector[64..72], cp.commit, .little);
    std.mem.writeInt(u64, sector[72..80], cp.base_index, .little);
    std.mem.writeInt(u64, sector[80..88], cp.base_term, .little);
    std.mem.writeInt(u64, sector[88..96], cp.tail_record, .little);
    std.mem.writeInt(u32, sector[28..32], checksum(sector), .little);
}

fn decodeCheckpoint(sector: *const [sector_size]u8) !Checkpoint {
    if (!std.mem.eql(u8, sector[0..8], checkpoint_magic)) return error.InvalidJournal;
    if (std.mem.readInt(u32, sector[28..32], .little) != checksum(sector)) return error.InvalidJournal;
    const generation = std.mem.readInt(u64, sector[8..16], .little);
    if (generation == 0 or sector[50] > 3) return error.InvalidJournal;
    return .{
        .generation = generation,
        .cluster = std.mem.readInt(u128, sector[32..48], .little),
        .member_count = sector[48],
        .member_index = sector[49],
        .vote = if (sector[50] == 3) null else sector[50],
        .term = std.mem.readInt(u64, sector[56..64], .little),
        .commit = std.mem.readInt(u64, sector[64..72], .little),
        .base_index = std.mem.readInt(u64, sector[72..80], .little),
        .base_term = std.mem.readInt(u64, sector[80..88], .little),
        .tail_record = std.mem.readInt(u64, sector[88..96], .little),
    };
}

fn decodeRecord(sector: *const [sector_size]u8) !Record {
    if (!std.mem.eql(u8, sector[0..8], record_magic)) return error.InvalidJournal;
    if (std.mem.readInt(u32, sector[28..32], .little) != checksum(sector)) return error.InvalidJournal;
    const length = std.mem.readInt(u32, sector[24..28], .little);
    const term = std.mem.readInt(u64, sector[16..24], .little);
    if (length > payload_max or term == 0) return error.InvalidJournal;
    return .{ .index = std.mem.readInt(u64, sector[8..16], .little), .term = term, .payload = sector[32..][0..length] };
}

const TestDisk = struct {
    bytes: [sector_size * 5]u8 = @splat(0),
    flushes: usize = 0,
    fn device(self: *TestDisk) Device {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }
    fn read(ctx: *anyopaque, offset: u64, bytes: []u8) !void {
        const self: *TestDisk = @ptrCast(@alignCast(ctx));
        @memcpy(bytes, self.bytes[@intCast(offset)..][0..bytes.len]);
    }
    fn write(ctx: *anyopaque, offset: u64, bytes: []const u8) !void {
        const self: *TestDisk = @ptrCast(@alignCast(ctx));
        @memcpy(self.bytes[@intCast(offset)..][0..bytes.len], bytes);
    }
    fn flush(ctx: *anyopaque) !void {
        const self: *TestDisk = @ptrCast(@alignCast(ctx));
        self.flushes += 1;
    }
};

test "journal persists records in a ring, recycles slots, and rejects middle corruption" {
    var disk: TestDisk = .{};
    var journal = try Journal.open(disk.device(), disk.bytes.len);
    try std.testing.expect(!journal.isFormatted());
    try journal.writeCheckpoint(.{ .cluster = 42, .member_count = 1, .member_index = 0, .tail_record = 1 });
    try std.testing.expectEqual(1, try journal.append(1, "first"));
    try std.testing.expectEqual(2, try journal.append(2, "second"));
    try std.testing.expectEqual(3, try journal.append(2, "third"));
    try std.testing.expectError(error.JournalFull, journal.append(2, "fourth"));

    // Advance tail_record to recycle slots 1 and 2, then wrap around the 3-slot ring.
    var cp = journal.checkpoint;
    cp.tail_record = 3;
    try journal.writeCheckpoint(cp);
    try std.testing.expectEqual(4, try journal.append(3, "fourth"));
    try std.testing.expectEqual(5, try journal.append(3, "fifth"));

    journal = try Journal.open(disk.device(), disk.bytes.len);
    try std.testing.expectEqual(5, journal.head);
    var buffer: [sector_size]u8 = undefined;
    try std.testing.expectEqualStrings("fifth", (try journal.read(5, &buffer)).payload);
    try std.testing.expectError(error.InvalidIndex, journal.read(2, &buffer));

    // Middle corruption (record 4, while record 5 is valid) fails closed.
    const slot4 = (4 - 1) % journal.capacity;
    disk.bytes[@intCast((checkpoint_sectors + slot4) * sector_size + 32)] ^= 1;
    try std.testing.expectError(error.InvalidJournal, Journal.open(disk.device(), disk.bytes.len));
}

test "journal recovers from torn tail write and preserves durable prefix on write/flush failure" {
    const FaultDisk = struct {
        bytes: [sector_size * 5]u8 = @splat(0),
        fail_write: enum { none, before, torn } = .none,
        fail_flush: bool = false,
        fn device(self: *@This()) Device {
            return .{ .context = self, .read = read, .write = write, .flush = flush };
        }
        fn read(ctx: *anyopaque, offset: u64, bytes: []u8) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            @memcpy(bytes, self.bytes[@intCast(offset)..][0..bytes.len]);
        }
        fn write(ctx: *anyopaque, offset: u64, bytes: []const u8) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            switch (self.fail_write) {
                .none => @memcpy(self.bytes[@intCast(offset)..][0..bytes.len], bytes),
                .before => return error.IoWriteFailed,
                .torn => {
                    @memcpy(self.bytes[@intCast(offset)..][0..34], bytes[0..34]);
                    return error.IoWriteFailed;
                },
            }
        }
        fn flush(ctx: *anyopaque) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (self.fail_flush) return error.IoFlushFailed;
        }
    };

    var disk: FaultDisk = .{};
    var journal = try Journal.open(disk.device(), disk.bytes.len);
    try journal.writeCheckpoint(.{ .cluster = 1, .member_count = 1, .member_index = 0, .tail_record = 1 });
    try std.testing.expectEqual(1, try journal.append(1, "ok"));

    // Clean write failure leaves prior durable prefix intact and stops live journal.
    disk.fail_write = .before;
    try std.testing.expectError(error.IoWriteFailed, journal.append(1, "lost"));
    try std.testing.expectError(error.JournalNeedsRecovery, journal.append(1, "after"));
    disk.fail_write = .none;
    journal = try Journal.open(disk.device(), disk.bytes.len);
    try std.testing.expectEqual(1, journal.head);

    // Flush failure after a complete sector write stops live journal; reopen recovers complete record.
    disk.fail_flush = true;
    try std.testing.expectError(error.IoFlushFailed, journal.append(2, "unflushed"));
    try std.testing.expectError(error.JournalNeedsRecovery, journal.append(2, "after"));
    disk.fail_flush = false;
    journal = try Journal.open(disk.device(), disk.bytes.len);
    try std.testing.expectEqual(2, journal.head);
    var buffer: [sector_size]u8 = undefined;
    try std.testing.expectEqualStrings("unflushed", (try journal.read(2, &buffer)).payload);

    // Torn write strictly at the tail is discarded on reopen, preserving records 1..2.
    disk.fail_write = .torn;
    try std.testing.expectError(error.IoWriteFailed, journal.append(2, "torn"));
    disk.fail_write = .none;
    journal = try Journal.open(disk.device(), disk.bytes.len);
    try std.testing.expectEqual(2, journal.head);
    try std.testing.expectEqual(3, try journal.append(2, "after-torn"));

    // Torn checkpoint sector falls back to the other valid alternating checkpoint.
    disk.fail_write = .torn;
    var cp = journal.checkpoint;
    cp.term = 9;
    try std.testing.expectError(error.IoWriteFailed, journal.writeCheckpoint(cp));
    disk.fail_write = .none;
    journal = try Journal.open(disk.device(), disk.bytes.len);
    try std.testing.expectEqual(0, journal.checkpoint.term);
    try std.testing.expectEqual(3, journal.head);
}
