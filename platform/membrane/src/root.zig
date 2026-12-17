//! Membrane — Gateway Ring business logic running as Revolution RutineSets on Detonation clusters.
//!
//! Architecture:
//!   - Ordinary Detonation clusters and clients only connect to any single live Gate.
//!   - Inside Membrane itself, Gates form an internal XOR-DHT ring (`GateRing`) for
//!     self-healing topology, Citadel failover, and distributed regional edge caching
//!     of BuddyBlocks backed by `behemoth.MemoryCache`.
//!   - All data is purely content-addressed BuddyBlocks (`BlockHash`) — never files.
const std = @import("std");
const behemoth = @import("behemoth");
const expansion = @import("expansion");

pub const types = @import("types.zig");
pub const ring = @import("ring.zig");
pub const admission = @import("admission.zig");
pub const rutines = @import("rutines.zig");

pub const BlockResolution = union(enum) {
    /// Served directly from this Gate's or a peer Gate's Behemoth MemoryCache (0 Citadel calls).
    cached_block: struct {
        bytes: []const u8,
        served_by_gate: types.GateId,
        was_local: bool,
    },
    /// Resolved via Citadel (Expansion): donor cluster NetEndpoints for direct P2P fetch.
    citadel_sources: []const expansion.storage.BlockSource,
    /// Rejected at Membrane boundary before touching Citadel.
    denied: admission.Decision,
};

/// Single Membrane Gate instance (runs on a 1-node Detonation cluster).
pub const MembraneGate = struct {
    allocator: std.mem.Allocator,
    id: types.GateId,
    region: types.RegionId,
    endpoint: types.NetEndpoint,
    policy: types.GatePolicy,
    ring: ring.GateRing,
    admission: admission.AdmissionController,
    cache: behemoth.MemoryCache,
    stats: types.GateStats = .{},

    pub fn init(
        allocator: std.mem.Allocator,
        id: types.GateId,
        region: types.RegionId,
        endpoint: types.NetEndpoint,
        policy: types.GatePolicy,
        cache_max_bytes: usize,
    ) !MembraneGate {
        var g = MembraneGate{
            .allocator = allocator,
            .id = id,
            .region = region,
            .endpoint = endpoint,
            .policy = policy,
            .ring = ring.GateRing.init(allocator, id, region),
            .admission = admission.AdmissionController.init(allocator, policy),
            .cache = try behemoth.MemoryCache.init(allocator, cache_max_bytes),
        };
        errdefer g.deinit();
        try g.ring.registerGate(.{
            .id = id,
            .region = region,
            .endpoint = endpoint,
            .online = true,
            .last_seen_ms = 0,
        });
        return g;
    }

    pub fn deinit(self: *MembraneGate) void {
        self.cache.deinit();
        self.admission.deinit();
        self.ring.deinit();
    }

    /// Cache a verified BuddyBlocks block in this Gate's Behemoth Buddy RAM MemoryCache.
    pub fn cacheBlock(self: *MembraneGate, hash: types.BlockHash, bytes: []const u8, now_ms: u64) !void {
        try self.cache.putVerified(hash, bytes, self.policy.cache_ttl_ms, now_ms);
    }

    /// Valkey-style key -> BlockHash link in Behemoth MemoryCache (deduplicated Buddy RAM block).
    pub fn putKey(self: *MembraneGate, key: []const u8, bytes: []const u8, now_ms: u64) !types.BlockHash {
        return self.cache.putKey(key, bytes, self.policy.cache_ttl_ms, now_ms);
    }

    /// Resolve a Valkey-style key directly through this Gate's Behemoth KV + Buddy RAM cache.
    pub fn resolveKey(self: *MembraneGate, req: admission.RequestMeta, key: []const u8, now_ms: u64) !?behemoth.MemoryCache.KeyValue {
        const decision = try self.admission.admit(req, now_ms);
        if (decision != .allow) return null;
        self.stats.admitted += 1;
        const found = try self.cache.getKey(key, now_ms);
        if (found != null) self.stats.local_cache_hits += 1;
        return found;
    }

    /// Resolve a BuddyBlocks request:
    ///   1. Admission control (auth + rate limit).
    ///   2. Local Behemoth MemoryCache hit -> terminates immediately (0 Citadel calls).
    ///   3. Internal Membrane XOR-DHT ring peer lookup (regional edge cache) -> 0 Citadel calls!
    ///   4. Fallback to Citadel (Expansion BlockDirectory) -> returns donor cluster NetEndpoints.
    pub fn resolveBlock(
        self: *MembraneGate,
        req: admission.RequestMeta,
        hash: types.BlockHash,
        now_ms: u64,
        peer_gates: []const *MembraneGate,
        citadel_dir: *expansion.storage.BlockDirectory,
        citadel_orch: *const expansion.orchestrator.Orchestrator,
        out_sources: *std.ArrayList(expansion.storage.BlockSource),
    ) !BlockResolution {
        const decision = try self.admission.admit(req, now_ms);
        if (decision != .allow) {
            switch (decision) {
                .deny_auth => self.stats.rejected_auth += 1,
                .deny_rate_limit => self.stats.rejected_rate_limit += 1,
                .deny_visibility => self.stats.rejected_visibility += 1,
                .deny_invalid => self.stats.rejected_invalid += 1,
                .allow => unreachable,
            }
            return .{ .denied = decision };
        }
        self.stats.admitted += 1;

        // 1. Local Behemoth MemoryCache check
        if (self.cache.get(hash, now_ms)) |bytes| {
            self.stats.local_cache_hits += 1;
            return .{ .cached_block = .{
                .bytes = bytes,
                .served_by_gate = self.id,
                .was_local = true,
            } };
        }

        // 2. Internal XOR-DHT ring edge-cache check (regional closest Gates first)
        var closest: std.ArrayList(types.GateNode) = .empty;
        defer closest.deinit(self.allocator);
        try self.ring.closestGates(hash, self.region, 3, &closest);
        for (closest.items) |target| {
            if (std.mem.eql(u8, &target.id, &self.id)) continue;
            for (peer_gates) |peer| {
                if (std.mem.eql(u8, &peer.id, &target.id)) {
                    if (peer.cache.get(hash, now_ms)) |bytes| {
                        self.stats.ring_cache_hits += 1;
                        return .{ .cached_block = .{
                            .bytes = bytes,
                            .served_by_gate = peer.id,
                            .was_local = false,
                        } };
                    }
                }
            }
        }

        // 3. Miss across Membrane ring -> ask Citadel (Expansion) for donor cluster NetEndpoints
        self.stats.citadel_forwards += 1;
        try citadel_dir.locateSources(hash, self.region, &citadel_orch.clusters, out_sources);
        return .{ .citadel_sources = out_sources.items };
    }
};

test {
    _ = types;
    _ = ring;
    _ = admission;
    _ = rutines;
}

test "End-to-end Membrane XOR-DHT ring + Behemoth MemoryCache + Citadel Expansion donor P2P endpoints" {
    const allocator = std.testing.allocator;

    // --- Citadel (Expansion) ---
    var orch = expansion.orchestrator.Orchestrator.init(allocator);
    defer orch.deinit();
    var dir = expansion.storage.BlockDirectory.init(allocator);
    defer dir.deinit();

    // Ordinary Detonation cluster #101 registers its P2P NetEndpoint in Citadel
    const donor_ep: types.NetEndpoint = .{ .ip = .{ 192, 168, 10, 101 }, .port = 4434 };
    try orch.registerCluster(.{
        .id = 101,
        .region = 1,
        .owner = 500,
        .endpoint = donor_ep,
        .total = .{ .cpu_millis = 4000, .ram_mib = 8192, .disk_gib = 200, .bandwidth_mbps = 1000 },
        .free = .{ .cpu_millis = 4000, .ram_mib = 8192, .disk_gib = 200, .bandwidth_mbps = 1000 },
        .reputation = 850,
    });

    var block_bytes: [4096]u8 = @splat(0x5A);
    const block_hash = behemoth.MemoryCache.computeHash(&block_bytes);
    try dir.registerBlock(block_hash, block_bytes.len, 500, 1, 101, .public_global, 2);

    // --- Membrane Ring (3 Gates in Region 1) ---
    const policy: types.GatePolicy = .{ .max_requests_per_window = 5, .rate_window_ms = 1000, .require_auth = true };
    var gate1 = try MembraneGate.init(allocator, types.deriveGateId("gate-eu-1"), 1, .{ .ip = .{ 10, 1, 0, 1 }, .port = 4434 }, policy, 64 * 1024);
    defer gate1.deinit();
    var gate2 = try MembraneGate.init(allocator, types.deriveGateId("gate-eu-2"), 1, .{ .ip = .{ 10, 1, 0, 2 }, .port = 4434 }, policy, 64 * 1024);
    defer gate2.deinit();
    var gate3 = try MembraneGate.init(allocator, types.deriveGateId("gate-eu-3"), 1, .{ .ip = .{ 10, 1, 0, 3 }, .port = 4434 }, policy, 64 * 1024);
    defer gate3.deinit();

    const all_gates = [_]*MembraneGate{ &gate1, &gate2, &gate3 };
    for (all_gates) |g| {
        for (all_gates) |peer| {
            try g.ring.registerGate(.{ .id = peer.id, .region = peer.region, .endpoint = peer.endpoint, .online = true, .last_seen_ms = 1000 });
        }
    }

    // 1. Client connects to Gate 1 (cache miss) -> Citadel returns donor cluster 101 with its P2P NetEndpoint
    var sources: std.ArrayList(expansion.storage.BlockSource) = .empty;
    defer sources.deinit(allocator);
    const res1 = try gate1.resolveBlock(.{ .client_id = 1, .is_public_read = true }, block_hash, 1000, &all_gates, &dir, &orch, &sources);
    switch (res1) {
        .citadel_sources => |list| {
            try std.testing.expectEqual(@as(usize, 1), list.len);
            try std.testing.expectEqual(@as(types.ClusterId, 101), list[0].cluster_id);
            try std.testing.expect(list[0].endpoint.eql(donor_ep));
        },
        else => return error.TestUnexpectedResult,
    }
    try std.testing.expectEqual(@as(u64, 1), gate1.stats.citadel_forwards);

    // 2. Store the SHA-256-verified BuddyBlocks block in the XOR-DHT-responsible Gate's Behemoth MemoryCache
    var owners: std.ArrayList(types.GateNode) = .empty;
    defer owners.deinit(allocator);
    try gate1.ring.closestGates(block_hash, 1, 1, &owners);
    const owner_id = owners.items[0].id;
    for (all_gates) |g| {
        if (std.mem.eql(u8, &g.id, &owner_id)) {
            try g.cacheBlock(block_hash, &block_bytes, 1000);
        }
    }

    // 3. Another client connects to a DIFFERENT Gate -> hits the XOR-DHT owner's Behemoth MemoryCache with 0 Citadel calls!
    const other_gate = if (!std.mem.eql(u8, &gate2.id, &owner_id)) &gate2 else &gate3;
    sources.clearRetainingCapacity();
    const res2 = try other_gate.resolveBlock(.{ .client_id = 2, .is_public_read = true }, block_hash, 1100, &all_gates, &dir, &orch, &sources);
    switch (res2) {
        .cached_block => |hit| {
            try std.testing.expect(!hit.was_local);
            try std.testing.expectEqualSlices(u8, &owner_id, &hit.served_by_gate);
            try std.testing.expectEqualSlices(u8, &block_bytes, hit.bytes);
        },
        else => return error.TestUnexpectedResult,
    }
    try std.testing.expectEqual(@as(u64, 0), other_gate.stats.citadel_forwards);
    try std.testing.expectEqual(@as(u64, 1), other_gate.stats.ring_cache_hits);

    // 4. Unauthorized control-plane call is dropped at Membrane with 0 Citadel calls!
    const res3 = try other_gate.resolveBlock(.{ .client_id = 3, .is_public_read = false, .token = null }, block_hash, 1100, &all_gates, &dir, &orch, &sources);
    try std.testing.expectEqual(admission.Decision.deny_auth, res3.denied);
    try std.testing.expectEqual(@as(u64, 0), other_gate.stats.citadel_forwards);

    // 5. Valkey-style KV link to BuddyBlocks block inside Membrane (0 Citadel calls, Buddy RAM deduplicated!)
    const kv_hash = try gate1.putKey("hot:route:eu", &block_bytes, 1100);
    try std.testing.expectEqualSlices(u8, &block_hash, &kv_hash);
    const kv_hit = (try gate1.resolveKey(.{ .client_id = 4, .is_public_read = true }, "hot:route:eu", 1150)) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualSlices(u8, &block_hash, &kv_hit.hash);
    try std.testing.expectEqualSlices(u8, &block_bytes, kv_hit.bytes);
    try std.testing.expectEqual(@as(usize, 4096), gate1.cache.stats().buddy_allocated_bytes);
}
