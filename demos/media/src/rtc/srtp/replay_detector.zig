const std = @import("std");

/// Sliding window replay detector, `size` is the window size in seqs and must be a multiple of the word size.
pub fn ReplayDetector(comptime size: u16) type {
    return struct {
        const Self = @This();
        const BitSet = std.bit_set.ArrayBitSet(usize, window_size);
        const MaskInt = BitSet.MaskInt;
        const word_bits = @bitSizeOf(MaskInt);

        pub const window_size = size;

        comptime {
            if (window_size == 0 or window_size % word_bits != 0) @compileError("window size must be a non zero multiple of the word size");
        }

        pub const Error = error{ Replayed, TooOld };

        /// Highest seq accepted.
        last_seq: u64,
        /// Every seq below this is either acked or too old.
        /// Only bits in (cumulative, last_seq] may be set.
        cumulative: u64,
        acked: BitSet,

        const WordIterator = struct {
            next_seq: u64,
            remaining: u64,

            fn init(start_seq: u64, end_seq: u64) WordIterator {
                std.debug.assert(start_seq <= end_seq and end_seq - start_seq < window_size);
                return .{ .next_seq = start_seq, .remaining = end_seq - start_seq + 1 };
            }

            /// Returns the word index, the bits of the word inside the range and the seq of the word's bit 0.
            fn next(self: *WordIterator) ?struct { usize, MaskInt, u64 } {
                if (self.remaining == 0) return null;

                const index = bitIndex(self.next_seq);
                const bit = index % word_bits;
                const len: usize = @intCast(@min(word_bits - bit, self.remaining));
                const ones = if (len == word_bits) ~@as(MaskInt, 0) else (@as(MaskInt, 1) << @intCast(len)) - 1;
                const base_seq = self.next_seq - bit;
                self.next_seq += len;
                self.remaining -= len;
                return .{ index / word_bits, ones << @intCast(bit), base_seq };
            }
        };

        pub fn init() Self {
            return .{
                .last_seq = 0,
                .cumulative = 0,
                .acked = .empty,
            };
        }

        pub fn check(replay_detector: *const Self, seq: u64) Error!void {
            if (seq > replay_detector.last_seq) return;
            if (replay_detector.last_seq - seq >= window_size) return error.TooOld;
            if (seq < replay_detector.cumulative or replay_detector.isBitSet(seq)) return error.Replayed;
        }

        pub fn accept(replay_detector: *Self, seq: u64) void {
            const cumulative = replay_detector.cumulative;
            if (seq < cumulative) return;

            if (seq == cumulative) {
                if (seq >= replay_detector.last_seq) {
                    // In order with nothing pending.
                    replay_detector.last_seq = seq;
                    replay_detector.cumulative = seq + 1;
                } else {
                    replay_detector.advanceCumulative(seq + 1);
                }
                return;
            }

            if (seq > replay_detector.last_seq) {
                replay_detector.last_seq = seq;
                // Slide the window, the new cumulative may land on an acked seq.
                if (seq - cumulative >= window_size) {
                    const lower = seq - window_size + 1;
                    replay_detector.setRange(cumulative, lower - 1, false);
                    replay_detector.acked.set(bitIndex(seq));
                    replay_detector.cumulative = lower;
                    if (replay_detector.isBitSet(lower)) replay_detector.advanceCumulative(lower);
                    return;
                }
            }

            replay_detector.acked.set(bitIndex(seq));
        }

        /// Moves the cumulative to the first unacked seq from `start_seq`, clearing the bits it passes.
        fn advanceCumulative(replay_detector: *Self, start_seq: u64) void {
            const first = replay_detector.firstUnacked(start_seq, replay_detector.last_seq) orelse replay_detector.last_seq + 1;
            if (first > start_seq) replay_detector.setRange(start_seq, first - 1, false);
            replay_detector.cumulative = first;
        }

        fn isRangeAcked(replay_detector: *const Self, start_seq: u64, end_seq: u64) bool {
            return replay_detector.firstUnacked(start_seq, end_seq) == null;
        }

        /// The lowest unset bit in an inclusive seq range.
        fn firstUnacked(replay_detector: *const Self, start_seq: u64, end_seq: u64) ?u64 {
            var it = WordIterator.init(start_seq, end_seq);
            while (it.next()) |word| {
                const index, const mask, const base_seq = word;
                const bits = ~replay_detector.acked.masks[index] & mask;
                if (bits != 0) return base_seq + @ctz(bits);
            }
            return null;
        }

        /// Sets the bits of an inclusive seq range, a range wider than the window sets all of them.
        fn setRange(replay_detector: *Self, start_seq: u64, end_seq: u64, value: bool) void {
            if (end_seq - start_seq >= window_size) {
                replay_detector.acked = if (value) .full else .empty;
                return;
            }

            var it = WordIterator.init(start_seq, end_seq);
            while (it.next()) |word| {
                const index, const mask, _ = word;
                if (value) replay_detector.acked.masks[index] |= mask else replay_detector.acked.masks[index] &= ~mask;
            }
        }

        inline fn bitIndex(seq: u64) usize {
            return @intCast(seq % window_size);
        }

        inline fn isBitSet(replay_detector: *const Self, seq: u64) bool {
            const index = bitIndex(seq);
            const mask = replay_detector.acked.masks[index / word_bits];
            return (mask >> @as(BitSet.ShiftInt, @truncate(index))) & 1 != 0;
        }
    };
}
