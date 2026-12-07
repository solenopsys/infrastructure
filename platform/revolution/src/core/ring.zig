const std = @import("std");
const Message = @import("message.zig").Message;

/// Bounded MPSC queue using a per-slot sequence number (Vyukov-style).
/// Capacity must be a power of two. A failed push never overwrites unread data.
pub fn Ring(comptime capacity: usize) type {
    if (capacity < 2 or !std.math.isPowerOfTwo(capacity)) @compileError("ring capacity must be a power of two >= 2");
    return struct {
        const Self = @This();
        const Slot = struct {
            sequence: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
            message: Message = .{},
        };

        slots: [capacity]Slot = undefined,
        enqueue_pos: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
        dequeue_pos: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),

        pub fn init() Self {
            var self = Self{};
            self.initInPlace();
            return self;
        }

        pub fn initInPlace(self: *Self) void {
            self.enqueue_pos = std.atomic.Value(usize).init(0);
            self.dequeue_pos = std.atomic.Value(usize).init(0);
            for (&self.slots, 0..) |*slot, i| {
                slot.sequence = std.atomic.Value(usize).init(i);
                slot.message = .{};
            }
        }

        pub fn push(self: *Self, message: Message) bool {
            var pos = self.enqueue_pos.load(.monotonic);
            while (true) {
                const slot = &self.slots[pos & (capacity - 1)];
                const seq = slot.sequence.load(.acquire);
                const difference = @as(isize, @intCast(seq)) - @as(isize, @intCast(pos));
                if (difference == 0) {
                    if (self.enqueue_pos.cmpxchgWeak(pos, pos + 1, .monotonic, .monotonic)) |actual| {
                        pos = actual;
                        continue;
                    }
                    slot.message = message;
                    slot.sequence.store(pos + 1, .release);
                    return true;
                }
                if (difference < 0) return false;
                pos = self.enqueue_pos.load(.monotonic);
            }
        }

        pub fn pop(self: *Self) ?Message {
            var pos = self.dequeue_pos.load(.monotonic);
            while (true) {
                const slot = &self.slots[pos & (capacity - 1)];
                const seq = slot.sequence.load(.acquire);
                const difference = @as(isize, @intCast(seq)) - @as(isize, @intCast(pos + 1));
                if (difference == 0) {
                    if (self.dequeue_pos.cmpxchgWeak(pos, pos + 1, .monotonic, .monotonic)) |actual| {
                        pos = actual;
                        continue;
                    }
                    const result = slot.message;
                    slot.sequence.store(pos + capacity, .release);
                    return result;
                }
                if (difference < 0) return null;
                pos = self.dequeue_pos.load(.monotonic);
            }
        }

        pub fn isEmpty(self: *Self) bool {
            return self.dequeue_pos.load(.acquire) == self.enqueue_pos.load(.acquire);
        }
    };
}
