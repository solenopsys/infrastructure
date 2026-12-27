//! Core types for Membrane — the boundary ring of Gates shielding the Citadel
//! (Expansion + Evolution) and providing distributed edge caching of BuddyBlocks.
const std = @import("std");
const expansion = @import("expansion");

pub const BlockHash = expansion.types.BlockHash;
pub const ClusterId = expansion.types.ClusterId;
pub const RegionId = expansion.types.RegionId;
pub const AccountId = expansion.types.AccountId;
pub const NetEndpoint = expansion.types.NetEndpoint;
pub const VisibilityPolicy = expansion.types.VisibilityPolicy;

/// 256-bit Gate identifier used as a coordinate in the internal Membrane XOR-DHT ring.
pub const GateId = [32]u8;
pub const ClientId = u64;
pub const AuthToken = [32]u8;

pub const GateNode = struct {
    id: GateId,
    region: RegionId,
    endpoint: NetEndpoint,
    /// Current load percentage [0..100].
    load_pct: u8 = 0,
    online: bool = true,
    last_seen_ms: u64 = 0,
};

pub const CitadelEndpoint = struct {
    id: u32,
    endpoint: NetEndpoint,
    healthy: bool = true,
    inflight: u32 = 0,
};

pub const GatePolicy = struct {
    /// Maximum requests allowed per client within `rate_window_ms`.
    max_requests_per_window: u32 = 64,
    rate_window_ms: u64 = 1000,
    /// Heartbeat timeout after which a peer Gate is evicted from the ring.
    gate_timeout_ms: u64 = 15_000,
    /// Default TTL for hot BuddyBlocks cached in Behemoth MemoryCache.
    cache_ttl_ms: u64 = 30_000,
    /// Require a valid AuthToken for mutating / private control-plane calls.
    require_auth: bool = true,
};

pub const GateStats = struct {
    admitted: u64 = 0,
    rejected_auth: u64 = 0,
    rejected_rate_limit: u64 = 0,
    rejected_visibility: u64 = 0,
    rejected_invalid: u64 = 0,
    local_cache_hits: u64 = 0,
    ring_cache_hits: u64 = 0,
    citadel_forwards: u64 = 0,
};

/// Compute the 256-bit XOR distance between two identifiers (GateId or BlockHash).
pub fn xorDistance(a: [32]u8, b: [32]u8) [32]u8 {
    var out: [32]u8 = undefined;
    for (&out, a, b) |*o, x, y| o.* = x ^ y;
    return out;
}

/// Compare two 256-bit big-endian distances: returns true if `a < b`.
pub fn distanceLessThan(a: [32]u8, b: [32]u8) bool {
    for (a, b) |x, y| {
        if (x != y) return x < y;
    }
    return false;
}

/// Derive a deterministic GateId from a label/seed via SHA-256.
pub fn deriveGateId(seed: []const u8) GateId {
    var id: GateId = undefined;
    std.crypto.hash.sha2.Sha256.hash(seed, &id, .{});
    return id;
}

test "xorDistance is symmetric, zero for identical keys, and totally ordered" {
    const a = deriveGateId("gate-eu-1");
    const b = deriveGateId("gate-eu-2");
    const zero = xorDistance(a, a);
    try std.testing.expectEqualSlices(u8, &@as([32]u8, @splat(0)), &zero);
    try std.testing.expectEqualSlices(u8, &xorDistance(a, b), &xorDistance(b, a));
    try std.testing.expect(distanceLessThan(zero, xorDistance(a, b)));
    try std.testing.expect(!distanceLessThan(xorDistance(a, b), zero));
}
