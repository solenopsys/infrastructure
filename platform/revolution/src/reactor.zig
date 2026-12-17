//! Work-conserving adaptive-poll reactor, tickless TimerWheel, and credit-based
//! flow-control channel for Revolution OS.
//!
//! Directly implements the algorithms formally verified in Lean 4:
//!   - `verification/src/software/ReactorModel.lean`
//!   - `verification/src/proofs/efficiency/WorkConservation.lean`
//!   - `verification/src/proofs/efficiency/CreditFlowControl.lean`
//!
//! All timing and hardware wakeup calls are abstracted behind comptime `Clock`
//! and `Wakeup` interfaces so unit tests run deterministically with `MockClock`
//! and `MockWakeup` (zero wall-clock sleeps, zero flakiness).
const std = @import("std");

pub const CoreState = union(enum) {
    running,
    spinning: u32,
    parked: ?u64,
};

pub const TimerEntry = struct {
    active: bool = false,
    id: u32 = 0,
    deadline: u64 = 0,
};

/// Fixed-capacity tickless timer wheel (zero heap allocation, freestanding).
/// Provides exact `nextDeadline()` for WFI sleep programming without fixed 10 ms polling.
pub fn TimerWheel(comptime capacity: usize) type {
    comptime {
        if (capacity == 0) @compileError("TimerWheel capacity must be > 0");
    }
    return struct {
        const Self = @This();

        entries: [capacity]TimerEntry = @splat(.{}),
        active_count: usize = 0,

        pub fn schedule(self: *Self, id: u32, deadline: u64) bool {
            // Update existing timer with same id in place if present.
            for (&self.entries) |*e| {
                if (e.active and e.id == id) {
                    e.deadline = deadline;
                    return true;
                }
            }
            for (&self.entries) |*e| {
                if (!e.active) {
                    e.* = .{ .active = true, .id = id, .deadline = deadline };
                    self.active_count += 1;
                    return true;
                }
            }
            return false;
        }

        pub fn cancel(self: *Self, id: u32) bool {
            for (&self.entries) |*e| {
                if (e.active and e.id == id) {
                    e.active = false;
                    self.active_count -= 1;
                    return true;
                }
            }
            return false;
        }

        pub fn hasExpired(self: *const Self, now: u64) bool {
            if (self.active_count == 0) return false;
            for (self.entries) |e| {
                if (e.active and e.deadline <= now) return true;
            }
            return false;
        }

        /// Returns the exact minimum deadline across all active timers.
        /// Mirrors `TimerWheel.nextDeadline` in `ReactorModel.lean`.
        pub fn nextDeadline(self: *const Self) ?u64 {
            if (self.active_count == 0) return null;
            var best: ?u64 = null;
            for (self.entries) |e| {
                if (!e.active) continue;
                best = if (best) |b| @min(b, e.deadline) else e.deadline;
            }
            return best;
        }

        /// Fires and removes all timers with `deadline <= now`, writing their IDs into `out`.
        pub fn advance(self: *Self, now: u64, out: []u32) usize {
            if (self.active_count == 0) return 0;
            var fired: usize = 0;
            for (&self.entries) |*e| {
                if (e.active and e.deadline <= now) {
                    if (fired < out.len) {
                        out[fired] = e.id;
                        fired += 1;
                    }
                    e.active = false;
                    self.active_count -= 1;
                }
            }
            return fired;
        }
    };
}

/// Credit-based backpressure channel (zero artificial sleep pacing).
/// Preserves `sender_credits + in_flight + returning_credits == capacity` at all times.
/// Mirrors `CreditChannel` in `CreditFlowControl.lean`.
pub const CreditChannel = struct {
    capacity: u32,
    sender_credits: u32,
    in_flight: u32 = 0,
    returning_credits: u32 = 0,

    pub fn init(capacity: u32) CreditChannel {
        std.debug.assert(capacity > 0);
        return .{
            .capacity = capacity,
            .sender_credits = capacity,
        };
    }

    pub fn invariantHolds(self: CreditChannel) bool {
        return self.sender_credits + self.in_flight + self.returning_credits == self.capacity;
    }

    pub fn canSend(self: CreditChannel) bool {
        return self.sender_credits > 0;
    }

    pub fn trySend(self: *CreditChannel) bool {
        if (self.sender_credits == 0) return false;
        self.sender_credits -= 1;
        self.in_flight += 1;
        return true;
    }

    pub fn consume(self: *CreditChannel) bool {
        if (self.in_flight == 0) return false;
        self.in_flight -= 1;
        self.returning_credits += 1;
        return true;
    }

    pub fn returnCredits(self: *CreditChannel) u32 {
        const returned = self.returning_credits;
        self.sender_credits += returned;
        self.returning_credits = 0;
        return returned;
    }
};

pub const WorkSnapshot = struct {
    ipc_ready: usize = 0,
    rx_ready: usize = 0,
    tx_ready: usize = 0,
    pending_irq: bool = false,

    pub fn any(self: WorkSnapshot) bool {
        return self.ipc_ready > 0 or self.rx_ready > 0 or self.tx_ready > 0 or self.pending_irq;
    }
};

/// Work-conserving adaptive-poll reactor parameterized by `Clock` and `Wakeup`
/// so hardware timers/IRQs and deterministic test mocks share the exact same state machine.
pub fn Reactor(comptime Clock: type, comptime Wakeup: type, comptime timer_capacity: usize) type {
    return struct {
        const Self = @This();

        clock: *Clock,
        wakeup: *Wakeup,
        spin_budget: u32,
        max_idle_ticks: u64,
        state: CoreState = .running,
        pending_irq: bool = false,
        timers: TimerWheel(timer_capacity) = .{},

        pub fn init(clock: *Clock, wakeup: *Wakeup, spin_budget: u32, max_idle_ticks: u64) Self {
            return .{
                .clock = clock,
                .wakeup = wakeup,
                .spin_budget = spin_budget,
                .max_idle_ticks = max_idle_ticks,
            };
        }

        pub fn raiseIrq(self: *Self) void {
            self.pending_irq = true;
        }

        /// Coalesced IPI notification: raises IRQ only if this core is currently parked.
        /// Mirrors `MultiCoreSystem.sendCommand` in `ReactorModel.lean`.
        pub fn notifyCrossCore(self: *Self) bool {
            switch (self.state) {
                .parked => {
                    self.pending_irq = true;
                    return true;
                },
                .running, .spinning => return false,
            }
        }

        pub fn hasWork(self: *const Self, work: WorkSnapshot, now: u64) bool {
            return work.any() or self.pending_irq or self.timers.hasExpired(now);
        }

        /// Executes one reactor control step:
        /// - If any work exists -> stays `.running`, clears `pending_irq`, never parks.
        /// - If no work exists -> spins for `spin_budget` steps, then executes
        ///   `maskInterrupts -> recheck -> park(exact_deadline)` to eliminate lost wakeups.
        pub fn step(self: *Self, work: WorkSnapshot, recheck: ?*const fn (*anyopaque) WorkSnapshot, recheck_ctx: ?*anyopaque) bool {
            const now = self.clock.now();
            if (self.hasWork(work, now)) {
                self.state = .running;
                self.pending_irq = false;
                return true;
            }

            switch (self.state) {
                .running => {
                    if (self.spin_budget > 0) {
                        self.state = .{ .spinning = self.spin_budget - 1 };
                        self.wakeup.cpuRelax();
                        return false;
                    }
                },
                .spinning => |rem| {
                    if (rem > 0) {
                        self.state = .{ .spinning = rem - 1 };
                        self.wakeup.cpuRelax();
                        return false;
                    }
                },
                .parked => {},
            }

            // Protocol: maskIRQ -> recheck(hasWork) -> park(nextDeadline) -> unmaskIRQ.
            self.wakeup.maskInterrupts();
            const now2 = self.clock.now();
            const fresh_work = if (recheck) |fn_ptr| fn_ptr(recheck_ctx.?) else work;
            if (self.hasWork(fresh_work, now2)) {
                self.wakeup.unmaskInterrupts();
                self.state = .running;
                self.pending_irq = false;
                return true;
            }

            const deadline = self.timers.nextDeadline();
            self.state = .{ .parked = deadline };
            const sleep_ticks = if (deadline) |d|
                (if (d > now2) @min(d - now2, self.max_idle_ticks) else 1)
            else
                self.max_idle_ticks;
            self.wakeup.waitForTimerMasked(sleep_ticks);
            self.wakeup.unmaskInterrupts();
            return false;
        }
    };
}

// ============================================================================
// Deterministic Mock Clock & Mock Wakeup Unit Tests
// ============================================================================

const MockClock = struct {
    ticks: u64 = 0,

    pub fn now(self: *MockClock) u64 {
        return self.ticks;
    }

    pub fn advance(self: *MockClock, delta: u64) void {
        self.ticks += delta;
    }
};

const MockWakeup = struct {
    clock: *MockClock,
    relax_calls: usize = 0,
    park_calls: usize = 0,
    last_sleep_ticks: u64 = 0,
    masked: bool = false,
    inject_irq_on_mask: bool = false,
    late_work: WorkSnapshot = .{},

    pub fn cpuRelax(self: *MockWakeup) void {
        self.relax_calls += 1;
        self.clock.advance(1);
    }

    pub fn maskInterrupts(self: *MockWakeup) void {
        self.masked = true;
        if (self.inject_irq_on_mask) {
            self.late_work.pending_irq = true;
            self.inject_irq_on_mask = false;
        }
    }

    pub fn unmaskInterrupts(self: *MockWakeup) void {
        self.masked = false;
    }

    pub fn waitForTimerMasked(self: *MockWakeup, ticks: u64) void {
        std.debug.assert(self.masked);
        self.park_calls += 1;
        self.last_sleep_ticks = ticks;
        self.clock.advance(ticks);
    }
};

test "work conservation: reactor never parks while any work exists" {
    var clock: MockClock = .{};
    var wakeup: MockWakeup = .{ .clock = &clock };
    var r = Reactor(MockClock, MockWakeup, 8).init(&clock, &wakeup, 4, 1000);

    for (0..20) |_| {
        const did_work = r.step(.{ .rx_ready = 1 }, null, null);
        try std.testing.expect(did_work);
        try std.testing.expectEqual(CoreState.running, r.state);
    }
    try std.testing.expectEqual(@as(usize, 0), wakeup.park_calls);
    try std.testing.expectEqual(@as(usize, 0), wakeup.relax_calls);
}

test "adaptive spin then tickless park with exact timer wheel deadline" {
    var clock: MockClock = .{ .ticks = 100 };
    var wakeup: MockWakeup = .{ .clock = &clock };
    var r = Reactor(MockClock, MockWakeup, 8).init(&clock, &wakeup, 3, 10_000);

    try std.testing.expect(r.timers.schedule(1, 500));
    try std.testing.expect(r.timers.schedule(2, 250));
    try std.testing.expect(r.timers.schedule(3, 900));
    try std.testing.expectEqual(@as(?u64, 250), r.timers.nextDeadline());

    // 3 empty steps spin (never park yet).
    for (0..3) |_| {
        try std.testing.expect(!r.step(.{}, null, null));
    }
    try std.testing.expectEqual(@as(usize, 3), wakeup.relax_calls);
    try std.testing.expectEqual(@as(usize, 0), wakeup.park_calls);

    // 4th empty step parks for exact remaining ticks until deadline 250 (250 - 103 = 147).
    try std.testing.expect(!r.step(.{}, null, null));
    try std.testing.expectEqual(@as(usize, 1), wakeup.park_calls);
    try std.testing.expectEqual(@as(u64, 147), wakeup.last_sleep_ticks);
    try std.testing.expectEqual(@as(u64, 250), clock.now());

    // Now timer #2 has expired -> next step immediately wakes to .running!
    try std.testing.expect(r.step(.{}, null, null));
    try std.testing.expectEqual(CoreState.running, r.state);
    var fired: [4]u32 = undefined;
    const count = r.timers.advance(clock.now(), &fired);
    try std.testing.expectEqual(@as(usize, 1), count);
    try std.testing.expectEqual(@as(u32, 2), fired[0]);
    try std.testing.expectEqual(@as(?u64, 500), r.timers.nextDeadline());
}

test "no lost wakeup: IRQ arriving after maskInterrupts aborts park" {
    var clock: MockClock = .{ .ticks = 10 };
    var wakeup: MockWakeup = .{ .clock = &clock, .inject_irq_on_mask = true };
    var r = Reactor(MockClock, MockWakeup, 4).init(&clock, &wakeup, 0, 1000);

    const Recheck = struct {
        fn check(ctx: *anyopaque) WorkSnapshot {
            const w: *MockWakeup = @ptrCast(@alignCast(ctx));
            return w.late_work;
        }
    };

    const did_work = r.step(.{}, Recheck.check, &wakeup);
    try std.testing.expect(did_work);
    try std.testing.expectEqual(CoreState.running, r.state);
    try std.testing.expectEqual(@as(usize, 0), wakeup.park_calls);
    try std.testing.expect(!wakeup.masked);
}

test "coalesced IPI only fires when target core is parked" {
    var clock: MockClock = .{};
    var wakeup: MockWakeup = .{ .clock = &clock };
    var r = Reactor(MockClock, MockWakeup, 4).init(&clock, &wakeup, 0, 1000);

    // Running core -> no IPI needed.
    try std.testing.expect(!r.notifyCrossCore());
    try std.testing.expect(!r.pending_irq);

    // Park the core, then notify -> IPI fires and next step wakes immediately.
    _ = r.step(.{}, null, null);
    try std.testing.expect(r.notifyCrossCore());
    try std.testing.expect(r.pending_irq);
    try std.testing.expect(r.step(.{}, null, null));
    try std.testing.expectEqual(CoreState.running, r.state);
}

test "credit channel streams 1 MiB block (22 fragments) over 4-slot ring with zero drops" {
    const total_fragments: usize = 22;
    const ring_slots: u32 = 4;
    var ch = CreditChannel.init(ring_slots);

    var sent: usize = 0;
    var received: usize = 0;
    while (received < total_fragments) {
        while (sent < total_fragments and ch.trySend()) {
            sent += 1;
            try std.testing.expect(ch.invariantHolds());
            try std.testing.expect(ch.in_flight <= ring_slots);
        }
        // Consumer drains available fragments and returns credits in batch.
        while (ch.consume()) {
            received += 1;
            try std.testing.expect(ch.invariantHolds());
        }
        _ = ch.returnCredits();
        try std.testing.expect(ch.invariantHolds());
    }
    try std.testing.expectEqual(total_fragments, sent);
    try std.testing.expectEqual(total_fragments, received);
    try std.testing.expectEqual(ring_slots, ch.sender_credits);
    try std.testing.expectEqual(@as(u32, 0), ch.in_flight);
}
