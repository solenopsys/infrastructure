//! Reusable hardware-independent asynchronous DMA slot queue for Revolution drivers
//! (VirtIO-blk, future NVMe, VirtIO-net, and user-space DMA routines).
//!
//! Tracks fixed-capacity in-flight DMA slots with O(1) acquire/release, batched
//! doorbell kicks (1 MMIO notify per burst), and flush-barrier ordering.
const std = @import("std");

pub fn DmaQueue(comptime slot_count: usize, comptime Tag: type) type {
    comptime {
        if (slot_count == 0 or @popCount(slot_count) != 1) {
            @compileError("DmaQueue slot_count must be a non-zero power of two");
        }
    }

    return struct {
        const Self = @This();
        pub const capacity: usize = slot_count;

        const Slot = struct {
            in_use: bool = false,
            is_barrier: bool = false,
            tag: Tag = undefined,
        };

        slots: [slot_count]Slot = @splat(.{}),
        free_stack: [slot_count]u16 = initFreeStack(),
        free_top: usize = slot_count,
        in_flight: usize = 0,
        pending_kicks: usize = 0,
        barrier_active: bool = false,

        fn initFreeStack() [slot_count]u16 {
            var stack: [slot_count]u16 = undefined;
            for (0..slot_count) |i| {
                stack[i] = @intCast(slot_count - 1 - i);
            }
            return stack;
        }

        pub fn reset(self: *Self) void {
            self.slots = @splat(.{});
            self.free_stack = initFreeStack();
            self.free_top = slot_count;
            self.in_flight = 0;
            self.pending_kicks = 0;
            self.barrier_active = false;
        }

        pub fn available(self: *const Self) usize {
            return self.free_top;
        }

        pub fn canSubmit(self: *const Self, is_barrier: bool) bool {
            if (self.free_top == 0) return false;
            if (self.barrier_active) return false;
            // A flush barrier waits until all prior writes have drained so the
            // device flushes every preceding write in strict order.
            if (is_barrier and self.in_flight > 0) return false;
            return true;
        }

        /// Acquire a free DMA slot and associate it with `tag`.
        /// Returns null when full or when a flush barrier must drain first.
        pub fn acquire(self: *Self, tag: Tag, is_barrier: bool) ?u16 {
            if (!self.canSubmit(is_barrier)) return null;
            self.free_top -= 1;
            const slot_id = self.free_stack[self.free_top];
            self.slots[slot_id] = .{
                .in_use = true,
                .is_barrier = is_barrier,
                .tag = tag,
            };
            self.in_flight += 1;
            self.pending_kicks += 1;
            if (is_barrier) self.barrier_active = true;
            return slot_id;
        }

        /// Returns true if one or more slots were acquired since the last doorbell kick,
        /// and resets the pending counter so the caller issues a single MMIO notify.
        pub fn takeKick(self: *Self) bool {
            if (self.pending_kicks == 0) return false;
            self.pending_kicks = 0;
            return true;
        }

        /// Complete an in-flight slot and return its associated tag.
        pub fn release(self: *Self, slot_id: u16) ?Tag {
            if (slot_id >= slot_count) return null;
            const slot = &self.slots[slot_id];
            if (!slot.in_use) return null;
            const tag = slot.tag;
            if (slot.is_barrier) self.barrier_active = false;
            slot.in_use = false;
            slot.is_barrier = false;
            self.in_flight -= 1;
            self.free_stack[self.free_top] = slot_id;
            self.free_top += 1;
            return tag;
        }
    };
}

test "DmaQueue batches kicks and enforces flush barrier ordering" {
    var q: DmaQueue(4, u32) = .{};
    try std.testing.expectEqual(@as(usize, 4), q.available());

    const s0 = q.acquire(100, false).?;
    const s1 = q.acquire(101, false).?;
    try std.testing.expectEqual(@as(usize, 2), q.in_flight);
    try std.testing.expect(q.takeKick());
    try std.testing.expect(!q.takeKick());

    // Flush barrier cannot submit while writes are still in flight.
    try std.testing.expect(q.acquire(200, true) == null);

    // Complete both writes -> barrier can now submit.
    try std.testing.expectEqual(@as(u32, 100), q.release(s0).?);
    try std.testing.expectEqual(@as(u32, 101), q.release(s1).?);
    const sb = q.acquire(200, true).?;
    try std.testing.expect(q.takeKick());

    // No new writes may bypass an active flush barrier.
    try std.testing.expect(q.acquire(102, false) == null);
    try std.testing.expectEqual(@as(u32, 200), q.release(sb).?);
    try std.testing.expectEqual(@as(usize, 4), q.available());
    try std.testing.expect(q.acquire(102, false) != null);
}
