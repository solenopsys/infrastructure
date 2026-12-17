//! Sharded cluster-level RAM cache built on top of `behemoth.MemoryCache` (Buddy RAM + KV).
//!
//! Aggregates RAM across all nodes of a Detonation cluster instead of blindly mirroring
//! everything on every node:
//!   - With `replication_factor = 1`, N nodes of M bytes provide ~N * M effective cache capacity.
//!   - With `replication_factor = 2`, hot/critical blocks survive a single node failure via
//!     automatic failover while still scaling capacity linearly (~N * M / 2).
//!   - Mixed policies allow cold entries at RF=1 and hot entries at RF=2 (e.g. ~60-75 GiB
//!     effective capacity on a 10 x 8 GiB cluster).
const std = @import("std");
const Allocator = std.mem.Allocator;
const mc = @import("memory_cache.zig");
const Error = @import("../errors.zig").Error;

pub const Hash = mc.Hash;
pub const MemoryCache = mc.MemoryCache;
pub const NodeId = u32;

pub const ClusterStats = struct {
    online_nodes: usize = 0,
    total_nodes: usize = 0,
    total_capacity_bytes: usize = 0,
    total_allocated_bytes: usize = 0,
    total_entries: usize = 0,
    primary_hits: u64 = 0,
    failover_hits: u64 = 0,
    misses: u64 = 0,
};

pub const LookupResult = struct {
    node_id: NodeId,
    hash: Hash,
    bytes: []const u8,
    was_failover: bool,
};

const CacheNode = struct {
    id: NodeId,
    online: bool = true,
    cache: MemoryCache,
};

pub const ClusterMemoryCache = struct {
    allocator: Allocator,
    nodes: std.ArrayList(CacheNode) = .empty,
    primary_hits: u64 = 0,
    failover_hits: u64 = 0,
    misses: u64 = 0,

    pub fn init(allocator: Allocator) ClusterMemoryCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ClusterMemoryCache) void {
        for (self.nodes.items) |*node| {
            node.cache.deinit();
        }
        self.nodes.deinit(self.allocator);
    }

    /// Add a cluster node with its own Buddy-managed RAM budget (`capacity_bytes`).
    pub fn addNode(self: *ClusterMemoryCache, id: NodeId, capacity_bytes: usize) Error!void {
        for (self.nodes.items) |n| {
            if (n.id == id) return error.DuplicateKey;
        }
        var cache = try MemoryCache.init(self.allocator, capacity_bytes);
        errdefer cache.deinit();
        try self.nodes.append(self.allocator, .{
            .id = id,
            .online = true,
            .cache = cache,
        });
    }

    pub fn setNodeOnline(self: *ClusterMemoryCache, id: NodeId, online: bool) bool {
        for (self.nodes.items) |*n| {
            if (n.id == id) {
                n.online = online;
                return true;
            }
        }
        return false;
    }

    pub fn stats(self: *const ClusterMemoryCache) ClusterStats {
        var s = ClusterStats{
            .total_nodes = self.nodes.items.len,
            .primary_hits = self.primary_hits,
            .failover_hits = self.failover_hits,
            .misses = self.misses,
        };
        for (self.nodes.items) |*n| {
            const ns = n.cache.stats();
            if (n.online) {
                s.online_nodes += 1;
                s.total_capacity_bytes += ns.max_bytes;
                s.total_allocated_bytes += ns.buddy_allocated_bytes;
                s.total_entries += ns.entries;
            }
        }
        return s;
    }

    /// Rendezvous (HRW) score for deterministic, balanced placement across cluster nodes
    /// with minimal key movement when a node joins or leaves.
    fn rendezvousScore(node_id: NodeId, routing_hash: Hash) u64 {
        var buf: [36]u8 = undefined;
        @memcpy(buf[0..32], &routing_hash);
        std.mem.writeInt(u32, buf[32..36], node_id, .little);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(&buf, &digest, .{});
        return std.mem.readInt(u64, digest[0..8], .little);
    }

    /// Select up to `count` online node indices ordered by highest Rendezvous score for `routing_hash`.
    fn selectTargets(self: *const ClusterMemoryCache, routing_hash: Hash, count: usize, out: *std.ArrayList(usize)) Error!void {
        const Scored = struct { idx: usize, score: u64 };
        var scored: std.ArrayList(Scored) = .empty;
        defer scored.deinit(self.allocator);

        for (self.nodes.items, 0..) |n, idx| {
            if (!n.online) continue;
            try scored.append(self.allocator, .{
                .idx = idx,
                .score = rendezvousScore(n.id, routing_hash),
            });
        }

        std.mem.sort(Scored, scored.items, {}, struct {
            fn lessThan(_: void, a: Scored, b: Scored) bool {
                return a.score > b.score;
            }
        }.lessThan);

        const take = @min(count, scored.items.len);
        for (scored.items[0..take]) |s| {
            try out.append(self.allocator, s.idx);
        }
    }

    /// Store a BuddyBlocks block on `replication_factor` cluster nodes (1 = max capacity, 2+ = HA).
    /// Returns the number of nodes that stored the block.
    pub fn putBlock(
        self: *ClusterMemoryCache,
        hash: Hash,
        data: []const u8,
        ttl_ms: u64,
        now_ms: u64,
        replication_factor: u8,
    ) Error!usize {
        if (replication_factor == 0) return error.InvalidValue;
        var targets: std.ArrayList(usize) = .empty;
        defer targets.deinit(self.allocator);
        try self.selectTargets(hash, replication_factor, &targets);
        if (targets.items.len == 0) return error.StorageFailure;

        var stored: usize = 0;
        for (targets.items) |idx| {
            try self.nodes.items[idx].cache.putVerified(hash, data, ttl_ms, now_ms);
            stored += 1;
        }
        return stored;
    }

    /// Lookup a BuddyBlocks block across up to `max_probes` candidate shards (primary first, then replicas).
    pub fn getBlock(self: *ClusterMemoryCache, hash: Hash, now_ms: u64, max_probes: u8) Error!?LookupResult {
        var targets: std.ArrayList(usize) = .empty;
        defer targets.deinit(self.allocator);
        try self.selectTargets(hash, @max(max_probes, 1), &targets);

        for (targets.items, 0..) |idx, probe_i| {
            if (self.nodes.items[idx].cache.get(hash, now_ms)) |bytes| {
                if (probe_i == 0) {
                    self.primary_hits += 1;
                } else {
                    self.failover_hits += 1;
                }
                return .{
                    .node_id = self.nodes.items[idx].id,
                    .hash = hash,
                    .bytes = bytes,
                    .was_failover = probe_i > 0,
                };
            }
        }
        self.misses += 1;
        return null;
    }

    /// Valkey-style cluster KV put: routes by hash(key) onto `replication_factor` shards,
    /// storing both the BuddyBlocks payload and the KV link on each target shard.
    pub fn putKey(
        self: *ClusterMemoryCache,
        key: []const u8,
        data: []const u8,
        ttl_ms: u64,
        now_ms: u64,
        replication_factor: u8,
    ) Error!Hash {
        if (replication_factor == 0) return error.InvalidValue;
        const route_hash = MemoryCache.computeHash(key);
        var targets: std.ArrayList(usize) = .empty;
        defer targets.deinit(self.allocator);
        try self.selectTargets(route_hash, replication_factor, &targets);
        if (targets.items.len == 0) return error.StorageFailure;

        var block_hash: Hash = undefined;
        for (targets.items) |idx| {
            block_hash = try self.nodes.items[idx].cache.putKey(key, data, ttl_ms, now_ms);
        }
        return block_hash;
    }

    /// Valkey-style cluster KV lookup: checks primary shard first, automatically fails over to replicas.
    pub fn getKey(self: *ClusterMemoryCache, key: []const u8, now_ms: u64, max_probes: u8) Error!?LookupResult {
        const route_hash = MemoryCache.computeHash(key);
        var targets: std.ArrayList(usize) = .empty;
        defer targets.deinit(self.allocator);
        try self.selectTargets(route_hash, @max(max_probes, 1), &targets);

        for (targets.items, 0..) |idx, probe_i| {
            if (try self.nodes.items[idx].cache.getKey(key, now_ms)) |kv_res| {
                if (probe_i == 0) {
                    self.primary_hits += 1;
                } else {
                    self.failover_hits += 1;
                }
                return .{
                    .node_id = self.nodes.items[idx].id,
                    .hash = kv_res.hash,
                    .bytes = kv_res.bytes,
                    .was_failover = probe_i > 0,
                };
            }
        }
        self.misses += 1;
        return null;
    }

    /// Invalidate a block across all online nodes that currently hold it.
    pub fn invalidateBlock(self: *ClusterMemoryCache, hash: Hash) usize {
        var removed: usize = 0;
        for (self.nodes.items) |*n| {
            if (n.online and n.cache.invalidate(hash)) removed += 1;
        }
        return removed;
    }
};

test "ClusterMemoryCache aggregates RAM across 10 nodes with RF=1 and fails over seamlessly with RF=2" {
    const allocator = std.testing.allocator;
    var cluster = ClusterMemoryCache.init(allocator);
    defer cluster.deinit();

    // 10 nodes x 16 KiB each = 160 KiB aggregated cluster cache capacity (40 blocks of 4 KiB total).
    // A single node can only hold 4 blocks of 4 KiB.
    for (1..11) |id| {
        try cluster.addNode(@intCast(id), 16 * 1024);
    }
    try std.testing.expectEqual(@as(usize, 160 * 1024), cluster.stats().total_capacity_bytes);

    // Store 16 distinct 4 KiB blocks with RF=1 (4x more than any single node's RAM!)
    var hashes: [16]Hash = undefined;
    for (0..16) |i| {
        var payload: [4096]u8 = @splat(@intCast(i + 1));
        payload[0] = @intCast(i);
        hashes[i] = MemoryCache.computeHash(&payload);
        const stored = try cluster.putBlock(hashes[i], &payload, 10_000, 1000, 1);
        try std.testing.expectEqual(@as(usize, 1), stored);
    }

    // All 16 blocks live simultaneously across the cluster (16 * 4 KiB = 64 KiB used, RF=1 -> 16 entries total)
    try std.testing.expectEqual(@as(usize, 16), cluster.stats().total_entries);
    try std.testing.expectEqual(@as(usize, 64 * 1024), cluster.stats().total_allocated_bytes);

    for (0..16) |i| {
        const hit = (try cluster.getBlock(hashes[i], 1100, 2)) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqual(@as(u8, @intCast(i)), hit.bytes[0]);
    }

    // Now store a critical hot key with RF=2 (replicated on 2 distinct cluster nodes)
    var hot_payload: [4096]u8 = @splat(0xEE);
    const hot_hash = try cluster.putKey("cluster:hot:config", &hot_payload, 10_000, 1100, 2);

    const first_hit = (try cluster.getKey("cluster:hot:config", 1200, 2)) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualSlices(u8, &hot_hash, &first_hit.hash);
    const primary_node = first_hit.node_id;

    // Kill the primary node -> lookup automatically succeeds from the 2nd replica!
    try std.testing.expect(cluster.setNodeOnline(primary_node, false));
    const failover_hit = (try cluster.getKey("cluster:hot:config", 1300, 2)) orelse return error.TestUnexpectedResult;
    try std.testing.expect(failover_hit.node_id != primary_node);
    try std.testing.expectEqualSlices(u8, &hot_payload, failover_hit.bytes);
}
