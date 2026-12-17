//! Internal XOR-DHT ring of Membrane Gates and Citadel route selector.
//!
//! Ordinary Detonation clusters and clients never participate in this DHT — they
//! only connect to any single live Gate. Inside Membrane itself, Gates form an
//! XOR-DHT ring to:
//!   1. Discover live peer Gates and evict failed Gates without a SPOF.
//!   2. Deterministically map any BuddyBlocks `BlockHash` to its regional edge-cache
//!      owner(s) in Behemoth MemoryCache so repeated reads terminate inside Membrane.
//!   3. Load-balance and fail over control-plane traffic toward healthy Citadel instances.
const std = @import("std");
const t = @import("types.zig");

pub const GateRing = struct {
    allocator: std.mem.Allocator,
    self_id: t.GateId,
    self_region: t.RegionId,
    peers: std.AutoHashMapUnmanaged(t.GateId, t.GateNode) = .empty,
    citadels: std.ArrayList(t.CitadelEndpoint) = .empty,

    pub fn init(allocator: std.mem.Allocator, self_id: t.GateId, self_region: t.RegionId) GateRing {
        return .{
            .allocator = allocator,
            .self_id = self_id,
            .self_region = self_region,
        };
    }

    pub fn deinit(self: *GateRing) void {
        self.peers.deinit(self.allocator);
        self.citadels.deinit(self.allocator);
    }

    pub fn registerGate(self: *GateRing, node: t.GateNode) !void {
        if (!node.endpoint.isValid()) return error.InvalidEndpoint;
        try self.peers.put(self.allocator, node.id, node);
    }

    pub fn heartbeat(self: *GateRing, id: t.GateId, load_pct: u8, now_ms: u64) !void {
        const node = self.peers.getPtr(id) orelse return error.GateNotFound;
        node.load_pct = @min(load_pct, 100);
        node.last_seen_ms = now_ms;
        node.online = true;
    }

    pub fn markOffline(self: *GateRing, id: t.GateId) void {
        if (self.peers.getPtr(id)) |node| {
            node.online = false;
        }
    }

    /// Mark peer Gates silent for longer than `timeout_ms` as offline.
    pub fn evictStale(self: *GateRing, now_ms: u64, timeout_ms: u64) usize {
        var evicted: usize = 0;
        var it = self.peers.valueIterator();
        while (it.next()) |node| {
            if (node.online and now_ms > node.last_seen_ms and (now_ms - node.last_seen_ms) > timeout_ms) {
                node.online = false;
                evicted += 1;
            }
        }
        return evicted;
    }

    pub fn onlineGateCount(self: *const GateRing) usize {
        var count: usize = 0;
        var it = self.peers.valueIterator();
        while (it.next()) |node| {
            if (node.online) count += 1;
        }
        return count;
    }

    /// Return up to `limit` online Gates ordered by:
    ///   1. Same region as `preferred_region` (when non-zero),
    ///   2. Closest 256-bit XOR distance to `target_hash`.
    /// Used both to locate the edge-cache owner for a `BlockHash` and for failover.
    pub fn closestGates(
        self: *const GateRing,
        target_hash: t.BlockHash,
        preferred_region: t.RegionId,
        limit: usize,
        out: *std.ArrayList(t.GateNode),
    ) !void {
        const Candidate = struct {
            node: t.GateNode,
            same_region: bool,
            dist: [32]u8,
        };

        var candidates: std.ArrayList(Candidate) = .empty;
        defer candidates.deinit(self.allocator);

        var it = self.peers.valueIterator();
        while (it.next()) |node| {
            if (!node.online) continue;
            try candidates.append(self.allocator, .{
                .node = node.*,
                .same_region = preferred_region != 0 and node.region == preferred_region,
                .dist = t.xorDistance(node.id, target_hash),
            });
        }

        std.mem.sort(Candidate, candidates.items, {}, struct {
            fn lessThan(_: void, a: Candidate, b: Candidate) bool {
                if (a.same_region != b.same_region) return a.same_region;
                return t.distanceLessThan(a.dist, b.dist);
            }
        }.lessThan);

        const count = @min(limit, candidates.items.len);
        for (candidates.items[0..count]) |c| {
            try out.append(self.allocator, c.node);
        }
    }

    pub fn registerCitadel(self: *GateRing, citadel: t.CitadelEndpoint) !void {
        if (!citadel.endpoint.isValid()) return error.InvalidEndpoint;
        for (self.citadels.items) |*existing| {
            if (existing.id == citadel.id) {
                existing.* = citadel;
                return;
            }
        }
        try self.citadels.append(self.allocator, citadel);
    }

    pub fn setCitadelHealth(self: *GateRing, id: u32, healthy: bool) void {
        for (self.citadels.items) |*c| {
            if (c.id == id) {
                c.healthy = healthy;
                return;
            }
        }
    }

    /// Pick the least-loaded healthy Citadel endpoint (automatic failover when one goes down).
    pub fn selectCitadel(self: *const GateRing) ?t.CitadelEndpoint {
        var best: ?t.CitadelEndpoint = null;
        for (self.citadels.items) |c| {
            if (!c.healthy) continue;
            if (best == null or c.inflight < best.?.inflight) {
                best = c;
            }
        }
        return best;
    }
};

test "GateRing routes BlockHash by region + XOR distance and fails over on stale Gates and Citadel" {
    const allocator = std.testing.allocator;
    const g1 = t.deriveGateId("gate-eu-1");
    const g2 = t.deriveGateId("gate-eu-2");
    const g3 = t.deriveGateId("gate-us-1");

    var ring = GateRing.init(allocator, g1, 1);
    defer ring.deinit();

    try ring.registerGate(.{ .id = g1, .region = 1, .endpoint = .{ .ip = .{ 10, 1, 0, 1 }, .port = 4434 }, .last_seen_ms = 1000 });
    try ring.registerGate(.{ .id = g2, .region = 1, .endpoint = .{ .ip = .{ 10, 1, 0, 2 }, .port = 4434 }, .last_seen_ms = 1000 });
    try ring.registerGate(.{ .id = g3, .region = 2, .endpoint = .{ .ip = .{ 10, 2, 0, 1 }, .port = 4434 }, .last_seen_ms = 1000 });

    const block_hash = t.deriveGateId("buddy-block-42");

    var closest: std.ArrayList(t.GateNode) = .empty;
    defer closest.deinit(allocator);
    try ring.closestGates(block_hash, 1, 3, &closest);
    try std.testing.expectEqual(@as(usize, 3), closest.items.len);
    // Region 1 gates must come before Region 2 gate
    try std.testing.expectEqual(@as(t.RegionId, 1), closest.items[0].region);
    try std.testing.expectEqual(@as(t.RegionId, 1), closest.items[1].region);
    try std.testing.expectEqual(@as(t.RegionId, 2), closest.items[2].region);

    // Closest owner goes stale -> evicted -> second gate becomes primary owner
    const primary_id = closest.items[0].id;
    try ring.heartbeat(closest.items[1].id, 20, 20_000);
    try ring.heartbeat(g3, 10, 20_000);
    try std.testing.expectEqual(@as(usize, 1), ring.evictStale(20_000, 15_000));

    closest.clearRetainingCapacity();
    try ring.closestGates(block_hash, 1, 2, &closest);
    try std.testing.expect(!std.mem.eql(u8, &closest.items[0].id, &primary_id));
    try std.testing.expectEqual(@as(t.RegionId, 1), closest.items[0].region);

    // Citadel selection & failover
    try ring.registerCitadel(.{ .id = 1, .endpoint = .{ .ip = .{ 10, 99, 0, 1 }, .port = 4434 }, .inflight = 5 });
    try ring.registerCitadel(.{ .id = 2, .endpoint = .{ .ip = .{ 10, 99, 0, 2 }, .port = 4434 }, .inflight = 2 });
    try std.testing.expectEqual(@as(u32, 2), ring.selectCitadel().?.id);

    ring.setCitadelHealth(2, false);
    try std.testing.expectEqual(@as(u32, 1), ring.selectCitadel().?.id);
}
