const std = @import("std");
const message = @import("message.zig");
const Helper = @import("helper.zig");
const TsnBitSet = @import("tsn_bit_set.zig");

const SackGenerator = @This();

pub const bitmap_bits = TsnBitSet.bitmap_bits;
pub const max_duplicates = 16;

received: TsnBitSet,
duplicates: [max_duplicates]u32,
duplicate_count: u8,

pub fn init(initial_tsn: u32) SackGenerator {
    return .{
        .received = .init(initial_tsn),
        .duplicates = undefined,
        .duplicate_count = 0,
    };
}

pub const TsnError = error{ OutOfWindow, Duplicate };

pub fn checkTsn(self: *SackGenerator, tsn: u32) TsnError!void {
    if (Helper.tsnLte(tsn, self.received.cumulative_tsn)) {
        @branchHint(.unlikely);
        self.recordDuplicate(tsn);
        return error.Duplicate;
    }

    const offset = tsn -% (self.received.cumulative_tsn +% 1);
    if (offset >= bitmap_bits - 1) return error.OutOfWindow;

    if (self.received.isAcked(tsn)) {
        @branchHint(.unlikely);
        self.recordDuplicate(tsn);
        return error.Duplicate;
    }
}

pub fn receiveTsn(self: *SackGenerator, tsn: u32) void {
    self.received.ack(tsn);
    self.received.advanceCumulativeTsn();
}

pub fn clearDuplicates(self: *SackGenerator) void {
    self.duplicate_count = 0;
}

pub fn setCumulativeTsn(self: *SackGenerator, cumulative_tsn: u32) void {
    self.received.setCumulativeTsn(cumulative_tsn);
    self.received.advanceCumulativeTsn();
}

pub fn writeSack(self: *const SackGenerator, buffer: []u8, a_rwnd: u32) u32 {
    std.debug.assert(buffer.len >= 16);

    const cumulative_tsn = self.received.cumulative_tsn;
    buffer[0] = @backingInt(message.ChunkType.sack);
    buffer[1] = 0; // flags
    std.mem.writeInt(u32, buffer[4..8], cumulative_tsn, .big);
    std.mem.writeInt(u32, buffer[8..12], a_rwnd, .big);

    var written: u32 = 16;
    var gap_block_count: u16 = 0;
    var it = self.received.iterateGapBlocks();
    while (it.next()) |block| {
        if (buffer.len - written < 4) break;
        std.mem.writeInt(u16, buffer[written..][0..2], @intCast(block.start -% cumulative_tsn), .big);
        std.mem.writeInt(u16, buffer[written + 2 ..][0..2], @intCast(block.end -% cumulative_tsn), .big);
        written += 4;
        gap_block_count += 1;
    }

    var duplicate_written: u16 = 0;
    for (self.duplicates[0..self.duplicate_count]) |tsn| {
        if (buffer.len - written < 4) break;
        std.mem.writeInt(u32, buffer[written..][0..4], tsn, .big);
        written += 4;
        duplicate_written += 1;
    }

    std.mem.writeInt(u16, buffer[12..14], gap_block_count, .big);
    std.mem.writeInt(u16, buffer[14..16], duplicate_written, .big);
    std.mem.writeInt(u16, buffer[2..4], @intCast(written), .big);
    return written;
}

/// Reneg the highest received TSN
pub fn reneg(self: *SackGenerator, tsn: u32) void {
    self.received.unack(tsn);
}

fn recordDuplicate(self: *SackGenerator, tsn: u32) void {
    if (self.duplicate_count >= max_duplicates) return;
    self.duplicates[self.duplicate_count] = tsn;
    self.duplicate_count += 1;
}
