const std = @import("std");
const message = @import("message.zig");
const Helper = @import("helper.zig");
const TsnBitSet = @import("tsn_bit_set.zig");

const SackHandler = @This();
const BitSet = std.bit_set.ArrayBitSet(usize, bitmap_bits);
const word_bits = @bitSizeOf(BitSet.MaskInt);
const bitIndex = TsnBitSet.bitIndex;

pub const bitmap_bits = TsnBitSet.bitmap_bits;

/// tsns acked by the cumulative tsn and the gap blocks.
acked: TsnBitSet,
/// 2-bit saturating miss indication counter per tsn, split into a low and a high bit plane.
miss_lo: BitSet,
miss_hi: BitSet,
/// tsns already fast retransmitted, they are not eligible for another fast retransmit.
fast_retransmitted: BitSet,

pub fn init(initial_tsn: u32) SackHandler {
    return .{
        .acked = .init(initial_tsn),
        .miss_lo = .empty,
        .miss_hi = .empty,
        .fast_retransmitted = .empty,
    };
}

pub fn validateSack(self: *const SackHandler, sack: *const message.Sack, highest_tsn_sent: u32) error{Discard}!void {
    if (Helper.tsnGt(self.acked.cumulative_tsn, sack.cumulative_tsn)) return error.Discard;
    if (Helper.tsnGt(sack.cumulative_tsn, highest_tsn_sent)) return error.Discard;

    var prev_end = sack.cumulative_tsn;
    var validate_it = sack.iterateGapAckBlocks();
    while (validate_it.nextBlock() catch return error.Discard) |block| {
        if (Helper.tsnLte(block.start, prev_end)) return error.Discard;
        if (Helper.tsnGt(block.end, highest_tsn_sent)) return error.Discard;
        prev_end = block.end;
    }
}

pub fn handleSack(self: *SackHandler, sack: *const message.Sack, fast_recovery: bool) bool {
    const cumulative_advanced = Helper.tsnGt(sack.cumulative_tsn, self.acked.cumulative_tsn);

    self.clearTsns(self.acked.cumulative_tsn +% 1, sack.cumulative_tsn);
    self.acked.setCumulativeTsn(sack.cumulative_tsn);
    self.acked.highest_tsn_received = sack.cumulative_tsn;

    var start_tsn = sack.cumulative_tsn +% 1;
    var htna: ?u32 = null;
    var it = sack.iterateGapAckBlocks();
    while (it.nextBlock() catch unreachable) |block| {
        self.acked.highest_tsn_received = block.end;
        self.acked.setRange(start_tsn, block.start -% 1, false);
        start_tsn = block.end +% 1;
        htna = self.acked.lastUnacked(block.start, block.end) orelse continue;
        self.acked.setRange(block.start, htna.?, true);
    }

    // RFC9260 - 7.2.4. miss indication counter incremented for all missing TSN in fast recovery mode.
    const end_tsn = if (cumulative_advanced and fast_recovery) self.acked.highest_tsn_received else htna orelse return false;
    return self.incrementMissCounts(sack.cumulative_tsn +% 1, end_tsn);
}

pub fn handleCumulativeTsn(self: *SackHandler, cumulative_tsn: u32) void {
    if (!Helper.tsnGt(cumulative_tsn, self.acked.cumulative_tsn)) return;
    self.clearTsns(self.acked.cumulative_tsn +% 1, cumulative_tsn);
    self.acked.setCumulativeTsn(cumulative_tsn);
}

pub fn isAcked(self: *const SackHandler, tsn: u32) bool {
    return self.acked.isAcked(tsn);
}

pub fn isRangeAcked(self: *const SackHandler, start_tsn: u32, end_tsn: u32) bool {
    return self.acked.isRangeAcked(start_tsn, end_tsn);
}

pub fn allAcked(self: *const SackHandler, highest_tsn_sent: u32) bool {
    return self.acked.allAcked(highest_tsn_sent);
}

pub fn iterateGapAcked(self: *const SackHandler) TsnBitSet.GapAckedIterator {
    return self.acked.iterateGapAcked();
}

pub fn markFastRetransmitted(self: *SackHandler, tsn: u32) void {
    self.fast_retransmitted.set(bitIndex(tsn));
}

pub fn clearFastRetransmit(self: *SackHandler) void {
    self.miss_lo = .empty;
    self.miss_hi = .empty;
    self.fast_retransmitted = .empty;
}

pub fn firstTsnWithThreeMisses(self: *const SackHandler, start_tsn: u32) ?u32 {
    var it = TsnBitSet.WordIterator.init(start_tsn, self.acked.highest_tsn_received, false);
    while (it.next()) |word| {
        const candidates = self.miss_hi.masks[word.index] & self.miss_lo.masks[word.index] &
            ~self.acked.acked_tsn.masks[word.index] & ~self.fast_retransmitted.masks[word.index];
        const bits = candidates & word.mask;
        if (bits != 0) return word.firstTsn(bits);
    }
    return null;
}

// RFC 3758
fn incrementMissCounts(self: *SackHandler, start_tsn: u32, end_tsn: u32) bool {
    var fast_retransmit = false;
    var it = TsnBitSet.WordIterator.init(start_tsn, end_tsn, false);
    while (it.next()) |word| {
        const missing = ~self.acked.acked_tsn.masks[word.index] & word.mask;

        // 2-bit saturating increment of (hi, lo) where missing is set: 00 -> 01 -> 10 -> 11 -> 11.
        const lo = self.miss_lo.masks[word.index];
        const hi = self.miss_hi.masks[word.index];
        const new_hi = hi | (lo & missing);
        const new_lo = (lo ^ missing) | (hi & lo);
        self.miss_hi.masks[word.index] = new_hi;
        self.miss_lo.masks[word.index] = new_lo;
        fast_retransmit = fast_retransmit or (new_hi & new_lo & missing & ~self.fast_retransmitted.masks[word.index]) != 0;
    }

    return fast_retransmit;
}

/// Clears the per-tsn state of tsns passed by the cumulative tsn, their bits are reused by tsn + bitmap_bits.
fn clearTsns(self: *SackHandler, start_tsn: u32, end_tsn: u32) void {
    if (Helper.tsnGt(start_tsn, end_tsn)) return;
    if (end_tsn -% start_tsn >= bitmap_bits) return self.clearFastRetransmit();

    var it = TsnBitSet.WordIterator.init(start_tsn, end_tsn, false);
    while (it.next()) |word| {
        self.miss_lo.masks[word.index] &= ~word.mask;
        self.miss_hi.masks[word.index] &= ~word.mask;
        self.fast_retransmitted.masks[word.index] &= ~word.mask;
    }
}

inline fn isBitSet(bit_set: *const BitSet, tsn: u32) bool {
    const index = bitIndex(tsn);
    return (bit_set.masks[index / word_bits] >> @as(BitSet.ShiftInt, @truncate(index))) & 1 != 0;
}
