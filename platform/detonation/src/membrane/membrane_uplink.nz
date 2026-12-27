//! Membrane Uplink resolver for every Detonation cluster ("cell of the super-organism").
//!
//! Ordinary Detonation clusters never run a DHT. Instead, each cluster only needs
//! to reach ANY single live Membrane Gate using a 4-tier bootstrap order:
//!   1. Local Behemoth KV cache (persisted live Gates from previous runs)
//!   2. Manual / operator-configured Gate endpoints
//!   3. DNS-resolved seed Gates
//!   4. Hardcoded fallback bootstrap Gates
//!
//! Once connected to one verified Gate (TLS pin checked against Eclipse spoofing),
//! the cell receives a snapshot of nearby regional Gates, persists them to local
//! `behemoth.KV`, and fails over automatically with exponential backoff if its
//! active Gate goes down.
const std = @import("std");
const behemoth = @import("behemoth");

pub const kv_gates_key = "detonation:membrane:gates";
const wire_magic = "MGAT";
const wire_version: u8 = 1;
const entry_wire_size: usize = 32 + 4 + 2 + 2 + 32 + 8; // id + ip + port + region + tls_pin + last_seen_ms = 80 bytes

pub const SourceTier = enum(u8) {
    local_cache = 0,
    manual = 1,
    dns_seed = 2,
    hardcoded_seed = 3,
};

pub const GateEntry = struct {
    id: [32]u8,
    ip: [4]u8,
    port: u16,
    region: u16,
    tls_pin: [32]u8,
    last_seen_ms: u64 = 0,
    tier: SourceTier = .local_cache,
    consecutive_failures: u8 = 0,
    backoff_until_ms: u64 = 0,

    pub fn isValid(self: GateEntry) bool {
        return self.port != 0 and (self.ip[0] != 0 or self.ip[1] != 0 or self.ip[2] != 0 or self.ip[3] != 0);
    }

    pub fn sameEndpoint(self: GateEntry, other: GateEntry) bool {
        return std.mem.eql(u8, &self.ip, &other.ip) and self.port == other.port;
    }
};

pub const DialOutcome = union(enum) {
    /// Connected to the Gate and received its verified TLS pin + nearby peer Gates.
    connected: struct {
        observed_tls_pin: [32]u8,
        ring_snapshot: []const GateEntry,
    },
    unreachable_gate,
};

pub const DialFn = *const fn (ctx: *anyopaque, target: GateEntry) DialOutcome;

pub const UplinkConfig = struct {
    preferred_region: u16 = 0,
    base_backoff_ms: u64 = 1_000,
    max_backoff_ms: u64 = 60_000,
    max_persisted_gates: usize = 16,
};

pub const MembraneUplink = struct {
    allocator: std.mem.Allocator,
    config: UplinkConfig,
    gates: std.ArrayList(GateEntry) = .empty,
    active_index: ?usize = null,
    /// Observability counters.
    connect_attempts: u64 = 0,
    pin_rejections: u64 = 0,
    failovers: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, config: UplinkConfig) MembraneUplink {
        return .{
            .allocator = allocator,
            .config = config,
        };
    }

    pub fn deinit(self: *MembraneUplink) void {
        self.gates.deinit(self.allocator);
    }

    pub fn activeGate(self: *const MembraneUplink) ?GateEntry {
        const idx = self.active_index orelse return null;
        return self.gates.items[idx];
    }

    /// Add or refresh a candidate Gate (deduplicated by `ip:port`, preserving best tier).
    pub fn addCandidate(self: *MembraneUplink, entry: GateEntry) !void {
        if (!entry.isValid()) return error.InvalidEndpoint;
        for (self.gates.items) |*existing| {
            if (existing.sameEndpoint(entry)) {
                existing.id = entry.id;
                existing.region = entry.region;
                existing.tls_pin = entry.tls_pin;
                if (entry.last_seen_ms > existing.last_seen_ms) {
                    existing.last_seen_ms = entry.last_seen_ms;
                }
                if (@intFromEnum(entry.tier) < @intFromEnum(existing.tier)) {
                    existing.tier = entry.tier;
                }
                return;
            }
        }
        try self.gates.append(self.allocator, entry);
    }

    /// Load previously persisted live Gates from local `behemoth.KV` as Tier 1 (`local_cache`).
    pub fn loadFromKv(self: *MembraneUplink, kv: behemoth.KV) !usize {
        const raw = (try kv.get(self.allocator, kv_gates_key)) orelse return 0;
        defer self.allocator.free(raw);

        var decoded: std.ArrayList(GateEntry) = .empty;
        defer decoded.deinit(self.allocator);
        try decodeEntries(self.allocator, raw, &decoded);

        var added: usize = 0;
        for (decoded.items) |e| {
            var local = e;
            local.tier = .local_cache;
            try self.addCandidate(local);
            added += 1;
        }
        return added;
    }

    /// Persist the top healthy Gates to local `behemoth.KV` for zero-seed warm restarts.
    pub fn saveToKv(self: *const MembraneUplink, kv: *behemoth.KV) !usize {
        var to_save: std.ArrayList(GateEntry) = .empty;
        defer to_save.deinit(self.allocator);

        for (self.gates.items) |g| {
            if (g.consecutive_failures == 0 and g.isValid()) {
                try to_save.append(self.allocator, g);
                if (to_save.items.len >= self.config.max_persisted_gates) break;
            }
        }
        const encoded = try encodeEntries(self.allocator, to_save.items);
        defer self.allocator.free(encoded);
        try kv.put(kv_gates_key, encoded);
        return to_save.items.len;
    }

    /// Pick the best available candidate Gate at `now_ms`:
    ///   1. Lowest `SourceTier` (local_cache -> manual -> dns_seed -> hardcoded_seed)
    ///   2. Same region as `config.preferred_region`
    ///   3. Fewest consecutive failures
    fn pickBestCandidate(self: *const MembraneUplink, now_ms: u64) ?usize {
        var best_idx: ?usize = null;
        for (self.gates.items, 0..) |g, i| {
            if (g.backoff_until_ms > now_ms) continue;
            if (best_idx == null) {
                best_idx = i;
                continue;
            }
            const cur = self.gates.items[best_idx.?];
            if (@intFromEnum(g.tier) != @intFromEnum(cur.tier)) {
                if (@intFromEnum(g.tier) < @intFromEnum(cur.tier)) best_idx = i;
                continue;
            }
            const g_reg = self.config.preferred_region != 0 and g.region == self.config.preferred_region;
            const c_reg = self.config.preferred_region != 0 and cur.region == self.config.preferred_region;
            if (g_reg != c_reg) {
                if (g_reg) best_idx = i;
                continue;
            }
            if (g.consecutive_failures < cur.consecutive_failures) {
                best_idx = i;
            }
        }
        return best_idx;
    }

    fn applyBackoff(self: *MembraneUplink, idx: usize, now_ms: u64) void {
        const g = &self.gates.items[idx];
        g.consecutive_failures = g.consecutive_failures +| 1;
        const shift: u6 = @intCast(@min(g.consecutive_failures - 1, 6));
        const delay = @min(self.config.base_backoff_ms << shift, self.config.max_backoff_ms);
        g.backoff_until_ms = now_ms + delay;
    }

    /// Connect to the best available Membrane Gate, verify its TLS pin, merge its
    /// returned ring snapshot, and persist updated live Gates to `kv` (if provided).
    pub fn connect(
        self: *MembraneUplink,
        dial_ctx: *anyopaque,
        dial_fn: DialFn,
        kv_opt: ?*behemoth.KV,
        now_ms: u64,
    ) !GateEntry {
        while (self.pickBestCandidate(now_ms)) |idx| {
            self.connect_attempts += 1;
            const target = self.gates.items[idx];
            switch (dial_fn(dial_ctx, target)) {
                .unreachable_gate => {
                    self.applyBackoff(idx, now_ms);
                },
                .connected => |conn| {
                    // Reject spoofed Gate if TLS pin does not match (Eclipse protection).
                    if (!std.crypto.timing_safe.eql([32]u8, conn.observed_tls_pin, target.tls_pin)) {
                        self.pin_rejections += 1;
                        self.applyBackoff(idx, now_ms);
                        continue;
                    }
                    // Success! Reset failure state and promote to local_cache tier.
                    self.gates.items[idx].consecutive_failures = 0;
                    self.gates.items[idx].backoff_until_ms = 0;
                    self.gates.items[idx].last_seen_ms = now_ms;
                    self.gates.items[idx].tier = .local_cache;
                    self.active_index = idx;

                    // Merge peer Gates from the ring snapshot.
                    for (conn.ring_snapshot) |peer| {
                        var promoted = peer;
                        promoted.tier = .local_cache;
                        promoted.last_seen_ms = now_ms;
                        try self.addCandidate(promoted);
                    }
                    if (kv_opt) |kv| {
                        _ = try self.saveToKv(kv);
                    }
                    return self.gates.items[self.active_index.?];
                },
            }
        }
        self.active_index = null;
        return error.NoReachableGates;
    }

    /// Mark the currently active Gate as failed and immediately fail over to the next live Gate.
    pub fn reportActiveFailureAndFailover(
        self: *MembraneUplink,
        dial_ctx: *anyopaque,
        dial_fn: DialFn,
        kv_opt: ?*behemoth.KV,
        now_ms: u64,
    ) !GateEntry {
        if (self.active_index) |idx| {
            self.applyBackoff(idx, now_ms);
            self.active_index = null;
            self.failovers += 1;
        }
        return self.connect(dial_ctx, dial_fn, kv_opt, now_ms);
    }
};

pub fn encodeEntries(allocator: std.mem.Allocator, entries: []const GateEntry) ![]u8 {
    const header_len = wire_magic.len + 1 + 2; // magic(4) + version(1) + count(2)
    const count: u16 = @intCast(@min(entries.len, std.math.maxInt(u16)));
    const out = try allocator.alloc(u8, header_len + @as(usize, count) * entry_wire_size);
    @memcpy(out[0..4], wire_magic);
    out[4] = wire_version;
    std.mem.writeInt(u16, out[5..7], count, .little);

    var off: usize = header_len;
    for (entries[0..count]) |e| {
        @memcpy(out[off..][0..32], &e.id);
        off += 32;
        @memcpy(out[off..][0..4], &e.ip);
        off += 4;
        std.mem.writeInt(u16, out[off..][0..2], e.port, .little);
        off += 2;
        std.mem.writeInt(u16, out[off..][0..2], e.region, .little);
        off += 2;
        @memcpy(out[off..][0..32], &e.tls_pin);
        off += 32;
        std.mem.writeInt(u64, out[off..][0..8], e.last_seen_ms, .little);
        off += 8;
    }
    return out;
}

pub fn decodeEntries(allocator: std.mem.Allocator, raw: []const u8, out: *std.ArrayList(GateEntry)) !void {
    const header_len = wire_magic.len + 1 + 2;
    if (raw.len < header_len or !std.mem.eql(u8, raw[0..4], wire_magic) or raw[4] != wire_version) {
        return error.BadFormat;
    }
    const count = std.mem.readInt(u16, raw[5..7], .little);
    if (raw.len != header_len + @as(usize, count) * entry_wire_size) return error.BadFormat;

    var off: usize = header_len;
    for (0..count) |_| {
        var e: GateEntry = undefined;
        e.id = raw[off..][0..32].*;
        off += 32;
        e.ip = raw[off..][0..4].*;
        off += 4;
        e.port = std.mem.readInt(u16, raw[off..][0..2], .little);
        off += 2;
        e.region = std.mem.readInt(u16, raw[off..][0..2], .little);
        off += 2;
        e.tls_pin = raw[off..][0..32].*;
        off += 32;
        e.last_seen_ms = std.mem.readInt(u64, raw[off..][0..8], .little);
        off += 8;
        e.tier = .local_cache;
        e.consecutive_failures = 0;
        e.backoff_until_ms = 0;
        try out.append(allocator, e);
    }
}

fn makePin(label: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(label, &out, .{});
    return out;
}

test "GateEntry wire codec round-trips and rejects malformed data" {
    const allocator = std.testing.allocator;
    const input = [_]GateEntry{
        .{ .id = makePin("g1"), .ip = .{ 10, 1, 0, 1 }, .port = 4434, .region = 1, .tls_pin = makePin("pin1"), .last_seen_ms = 5000 },
        .{ .id = makePin("g2"), .ip = .{ 10, 2, 0, 2 }, .port = 4434, .region = 2, .tls_pin = makePin("pin2"), .last_seen_ms = 6000 },
    };
    const bytes = try encodeEntries(allocator, &input);
    defer allocator.free(bytes);

    var decoded: std.ArrayList(GateEntry) = .empty;
    defer decoded.deinit(allocator);
    try decodeEntries(allocator, bytes, &decoded);
    try std.testing.expectEqual(@as(usize, 2), decoded.items.len);
    try std.testing.expect(decoded.items[0].sameEndpoint(input[0]));
    try std.testing.expectEqualSlices(u8, &input[1].tls_pin, &decoded.items[1].tls_pin);

    try std.testing.expectError(error.BadFormat, decodeEntries(allocator, "BAD!", &decoded));
}

test "MembraneUplink cold-starts from seed, blocks spoofed TLS pin, persists to Behemoth KV, warm-restarts, and fails over" {
    const allocator = std.testing.allocator;

    var store = behemoth.Store.init(allocator);
    defer store.deinit();
    var kv = try behemoth.KV.create(&store, .{});

    const spoofed_seed: GateEntry = .{
        .id = makePin("spoof"),
        .ip = .{ 10, 0, 0, 1 },
        .port = 4434,
        .region = 1,
        .tls_pin = makePin("expected-pin"),
        .tier = .hardcoded_seed,
    };
    const good_seed: GateEntry = .{
        .id = makePin("seed-eu"),
        .ip = .{ 10, 0, 0, 2 },
        .port = 4434,
        .region = 1,
        .tls_pin = makePin("seed-eu-pin"),
        .tier = .hardcoded_seed,
    };
    const regional_peer: GateEntry = .{
        .id = makePin("gate-eu-2"),
        .ip = .{ 10, 1, 0, 2 },
        .port = 4434,
        .region = 1,
        .tls_pin = makePin("gate-eu-2-pin"),
    };

    const MockNet = struct {
        seed_down: bool = false,
        snapshot: [1]GateEntry,

        fn dial(raw: *anyopaque, target: GateEntry) DialOutcome {
            const self: *@This() = @ptrCast(@alignCast(raw));
            // 10.0.0.1 is a MITM/spoofed Gate presenting the wrong TLS pin!
            if (target.ip[3] == 1) {
                return .{ .connected = .{
                    .observed_tls_pin = makePin("attacker-fake-pin"),
                    .ring_snapshot = &.{},
                } };
            }
            if (target.ip[3] == 2 and target.ip[1] == 0) {
                if (self.seed_down) return .unreachable_gate;
                return .{ .connected = .{
                    .observed_tls_pin = makePin("seed-eu-pin"),
                    .ring_snapshot = &self.snapshot,
                } };
            }
            if (target.ip[1] == 1 and target.ip[3] == 2) {
                return .{ .connected = .{
                    .observed_tls_pin = makePin("gate-eu-2-pin"),
                    .ring_snapshot = &.{},
                } };
            }
            return .unreachable_gate;
        }
    };

    var net = MockNet{ .snapshot = .{regional_peer} };

    // 1. Cold start: empty KV -> tries spoofed seed (rejected by TLS pin!), connects to good_seed,
    //    receives regional_peer snapshot, and persists both live Gates to Behemoth KV.
    var cell1 = MembraneUplink.init(allocator, .{ .preferred_region = 1 });
    defer cell1.deinit();
    try std.testing.expectEqual(@as(usize, 0), try cell1.loadFromKv(kv));
    try cell1.addCandidate(spoofed_seed);
    try cell1.addCandidate(good_seed);

    const connected1 = try cell1.connect(&net, MockNet.dial, &kv, 1000);
    try std.testing.expect(connected1.sameEndpoint(good_seed));
    try std.testing.expectEqual(@as(u64, 1), cell1.pin_rejections);

    // 2. Active Gate fails -> automatic backoff + failover to regional_peer from snapshot!
    net.seed_down = true;
    const failed_over = try cell1.reportActiveFailureAndFailover(&net, MockNet.dial, &kv, 2000);
    try std.testing.expect(failed_over.sameEndpoint(regional_peer));
    try std.testing.expectEqual(@as(u64, 1), cell1.failovers);

    // 3. Warm restart of the cell: loads live regional_peer directly from Behemoth KV with ZERO seeds!
    var cell2 = MembraneUplink.init(allocator, .{ .preferred_region = 1 });
    defer cell2.deinit();
    try std.testing.expectEqual(@as(usize, 1), try cell2.loadFromKv(kv));
    const warm_connected = try cell2.connect(&net, MockNet.dial, &kv, 3000);
    try std.testing.expect(warm_connected.sameEndpoint(regional_peer));
    try std.testing.expectEqual(@as(u64, 1), cell2.connect_attempts);
}
