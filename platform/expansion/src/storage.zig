const std = @import("std");
const sec = @import("rutineset").security;
const t = @import("types.zig");

pub const BlockRecord = struct {
    hash: t.BlockHash,
    size_bytes: u64,
    owner: t.AccountId,
    origin_region: t.RegionId,
    visibility: t.VisibilityPolicy,
    min_replicas: u16 = 2,
    epoch: t.Epoch = 1,
    replicas: std.ArrayList(t.ReplicaInfo) = .empty,
    /// Demand counter per region (number of block requests since last rebalance).
    demand_by_region: std.AutoHashMapUnmanaged(t.RegionId, u32) = .empty,

    pub fn deinit(self: *BlockRecord, allocator: std.mem.Allocator) void {
        self.replicas.deinit(allocator);
        self.demand_by_region.deinit(allocator);
    }

    pub fn hasReplicaOn(self: *const BlockRecord, cluster_id: t.ClusterId) bool {
        for (self.replicas.items) |r| {
            if (r.cluster_id == cluster_id) return true;
        }
        return false;
    }
};

pub const BlockSource = struct {
    cluster_id: t.ClusterId,
    endpoint: t.NetEndpoint,
    region: t.RegionId,
    reputation: u16,
    same_region: bool,
};

/// Global BuddyBlocks directory, ownership, reputation feedback, and cascade replication planner.
pub const BlockDirectory = struct {
    allocator: std.mem.Allocator,
    blocks: std.AutoHashMapUnmanaged(t.BlockHash, BlockRecord) = .empty,

    pub fn init(allocator: std.mem.Allocator) BlockDirectory {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *BlockDirectory) void {
        var it = self.blocks.valueIterator();
        while (it.next()) |rec| rec.deinit(self.allocator);
        self.blocks.deinit(self.allocator);
    }

    pub fn registerBlock(
        self: *BlockDirectory,
        hash: t.BlockHash,
        size_bytes: u64,
        owner: t.AccountId,
        origin_region: t.RegionId,
        initial_cluster: t.ClusterId,
        visibility: t.VisibilityPolicy,
        min_replicas: u16,
    ) !void {
        if (self.blocks.contains(hash)) return error.BlockAlreadyRegistered;
        var rec = BlockRecord{
            .hash = hash,
            .size_bytes = size_bytes,
            .owner = owner,
            .origin_region = origin_region,
            .visibility = visibility,
            .min_replicas = min_replicas,
            .epoch = 1,
        };
        errdefer rec.deinit(self.allocator);
        try rec.replicas.append(self.allocator, .{
            .cluster_id = initial_cluster,
            .epoch = 1,
        });
        try self.blocks.put(self.allocator, hash, rec);
    }

    /// Check the received ciphertext before acknowledging a replica.
    pub fn confirmPage(self: *BlockDirectory, expected: t.BlockHash, page: *const [4096]u8, cluster: t.ClusterNode) !void {
        const rec = self.blocks.getPtr(expected) orelse return error.BlockNotFound;
        if (!isPlacementAllowed(rec, &cluster)) return error.PlacementDenied;
        if (rec.size_bytes != page.len or !std.mem.eql(u8, &expected, &sec.hash(page))) return error.InvalidBlock;
        try self.confirmReplica(expected, cluster.id);
    }

    pub fn confirmReplica(self: *BlockDirectory, hash: t.BlockHash, cluster_id: t.ClusterId) !void {
        const rec = self.blocks.getPtr(hash) orelse return error.BlockNotFound;
        if (rec.hasReplicaOn(cluster_id)) return;
        rec.epoch += 1;
        try rec.replicas.append(self.allocator, .{
            .cluster_id = cluster_id,
            .epoch = rec.epoch,
        });
    }

    /// Record demand from `requester_region` and return sorted online candidate sources.
    pub fn locateSources(
        self: *BlockDirectory,
        hash: t.BlockHash,
        requester_region: t.RegionId,
        clusters: *const std.AutoHashMapUnmanaged(t.ClusterId, t.ClusterNode),
        out_sources: *std.ArrayList(BlockSource),
    ) !void {
        const rec = self.blocks.getPtr(hash) orelse return error.BlockNotFound;
        const gop = try rec.demand_by_region.getOrPut(self.allocator, requester_region);
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* += 1;

        for (rec.replicas.items) |r| {
            const node = clusters.get(r.cluster_id) orelse continue;
            if (node.status == .offline or !isPlacementAllowed(rec, &node)) continue;
            try out_sources.append(self.allocator, .{
                .cluster_id = node.id,
                .endpoint = node.endpoint,
                .region = node.region,
                .reputation = node.reputation,
                .same_region = node.region == requester_region,
            });
        }

        // Prefer same-region sources first, then higher reputation.
        std.mem.sort(BlockSource, out_sources.items, {}, struct {
            fn lessThan(_: void, a: BlockSource, b: BlockSource) bool {
                if (a.same_region != b.same_region) return a.same_region;
                return a.reputation > b.reputation;
            }
        }.lessThan);
    }

    /// Update replica counters and cluster reputation based on client hash verification.
    pub fn recordServeOutcome(
        self: *BlockDirectory,
        hash: t.BlockHash,
        cluster_id: t.ClusterId,
        verified_ok: bool,
        clusters: *std.AutoHashMapUnmanaged(t.ClusterId, t.ClusterNode),
    ) !void {
        const rec = self.blocks.getPtr(hash) orelse return error.BlockNotFound;
        for (rec.replicas.items) |*r| {
            if (r.cluster_id == cluster_id) {
                if (verified_ok) {
                    r.verified_serves += 1;
                } else {
                    r.failed_serves += 1;
                }
                break;
            }
        }
        if (clusters.getPtr(cluster_id)) |node| {
            if (verified_ok) {
                node.reputation = @min(@as(u16, 1000), node.reputation + 2);
            } else {
                node.reputation = if (node.reputation > 50) node.reputation - 50 else 0;
            }
        }
    }

    /// Plan one cascade wave (1 -> 2 -> 4 -> ...) of copies for a hot block in `target_region`.
    /// Each online donor can issue at most one outgoing copy per wave.
    pub fn planCascadeWave(
        self: *const BlockDirectory,
        hash: t.BlockHash,
        target_region: t.RegionId,
        demand_threshold: u32,
        clusters: *const std.AutoHashMapUnmanaged(t.ClusterId, t.ClusterNode),
        commands: *std.ArrayList(t.CopyCommand),
    ) !void {
        const rec = self.blocks.getPtr(hash) orelse return error.BlockNotFound;
        const demand = rec.demand_by_region.get(target_region) orelse 0;
        if (demand < demand_threshold) return;

        // Collect online donors (each donor can seed 1 new replica per cascade step).
        var donors: std.ArrayList(t.ClusterId) = .empty;
        defer donors.deinit(self.allocator);
        for (rec.replicas.items) |r| {
            const node = clusters.get(r.cluster_id) orelse continue;
            if (node.status == .online) try donors.append(self.allocator, node.id);
        }
        if (donors.items.len == 0) return;

        // Find eligible target clusters in `target_region` without this block.
        var targets: std.ArrayList(t.ClusterId) = .empty;
        defer targets.deinit(self.allocator);
        var it = clusters.valueIterator();
        while (it.next()) |node| {
            if (node.status != .online) continue;
            if (node.region != target_region) continue;
            if (rec.hasReplicaOn(node.id)) continue;
            if (!isPlacementAllowed(rec, node)) continue;
            if (node.free.disk_gib == 0) continue;
            try targets.append(self.allocator, node.id);
        }

        const wave_count = @min(donors.items.len, targets.items.len);
        for (0..wave_count) |i| {
            const donor_ep = if (clusters.get(donors.items[i])) |d| d.endpoint else t.NetEndpoint{};
            try commands.append(self.allocator, .{
                .block = hash,
                .from_cluster = donors.items[i],
                .donor_endpoint = donor_ep,
                .to_cluster = targets.items[i],
                .epoch = rec.epoch + 1,
            });
        }
    }

    /// Anti-entropy / failure recovery: generate repair commands for blocks below `min_replicas`.
    pub fn planFailureRepair(
        self: *const BlockDirectory,
        clusters: *const std.AutoHashMapUnmanaged(t.ClusterId, t.ClusterNode),
        commands: *std.ArrayList(t.CopyCommand),
    ) !void {
        var bit = self.blocks.valueIterator();
        while (bit.next()) |rec| {
            var healthy_donor: ?t.ClusterId = null;
            var healthy_count: u16 = 0;
            for (rec.replicas.items) |r| {
                const node = clusters.get(r.cluster_id) orelse continue;
                if (node.status == .online) {
                    healthy_count += 1;
                    if (healthy_donor == null) healthy_donor = node.id;
                }
            }
            if (healthy_count >= rec.min_replicas) continue;
            const donor = healthy_donor orelse continue;
            var needed = rec.min_replicas - healthy_count;

            var cit = clusters.valueIterator();
            while (cit.next()) |node| {
                if (needed == 0) break;
                if (node.status != .online) continue;
                if (rec.hasReplicaOn(node.id)) continue;
                if (!isPlacementAllowed(rec, node)) continue;
                if (node.free.disk_gib == 0) continue;
                const donor_ep = if (clusters.get(donor)) |d| d.endpoint else t.NetEndpoint{};
                try commands.append(self.allocator, .{
                    .block = rec.hash,
                    .from_cluster = donor,
                    .donor_endpoint = donor_ep,
                    .to_cluster = node.id,
                    .epoch = rec.epoch + 1,
                });
                needed -= 1;
            }
        }
    }
};

fn isPlacementAllowed(rec: *const BlockRecord, node: *const t.ClusterNode) bool {
    return switch (rec.visibility) {
        .public_global => true,
        .regional_only => node.region == rec.origin_region,
        .private_owner => node.owner == rec.owner,
    };
}
