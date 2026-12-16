const std = @import("std");
const t = @import("types.zig");
const storage = @import("storage.zig");

/// Global network orchestrator: cluster discovery, failure detection,
/// data-locality-aware workload scheduling, and Evolution settlement batching.
pub const Orchestrator = struct {
    allocator: std.mem.Allocator,
    clusters: std.AutoHashMapUnmanaged(t.ClusterId, t.ClusterNode) = .empty,
    directory: storage.BlockDirectory,
    pending_receipts: std.ArrayList(t.UsageReceipt) = .empty,
    heartbeat_timeout_ms: u64 = 15_000,

    pub fn init(allocator: std.mem.Allocator) Orchestrator {
        return .{
            .allocator = allocator,
            .directory = storage.BlockDirectory.init(allocator),
        };
    }

    pub fn deinit(self: *Orchestrator) void {
        self.clusters.deinit(self.allocator);
        self.directory.deinit();
        self.pending_receipts.deinit(self.allocator);
    }

    pub fn registerCluster(self: *Orchestrator, node: t.ClusterNode) !void {
        try self.clusters.put(self.allocator, node.id, node);
    }

    pub fn heartbeat(self: *Orchestrator, cluster_id: t.ClusterId, now_ms: u64) !void {
        const node = self.clusters.getPtr(cluster_id) orelse return error.UnknownCluster;
        node.last_heartbeat_ms = now_ms;
        if (node.status == .offline) node.status = .online;
    }

    /// Mark clusters whose heartbeat expired as `.offline`. Returns number of newly offline clusters.
    pub fn sweepDeadClusters(self: *Orchestrator, now_ms: u64) u32 {
        var marked: u32 = 0;
        var it = self.clusters.valueIterator();
        while (it.next()) |node| {
            if (node.status != .offline and now_ms > node.last_heartbeat_ms + self.heartbeat_timeout_ms) {
                node.status = .offline;
                marked += 1;
            }
        }
        return marked;
    }

    /// Ray-style data-locality + region + owner-priority + reputation workload scheduler.
    pub fn scheduleWorkload(self: *Orchestrator, req: t.WorkloadRequest) !t.PlacementDecision {
        var best: ?t.PlacementDecision = null;

        var it = self.clusters.valueIterator();
        while (it.next()) |node| {
            if (node.status != .online) continue;
            if (!node.free.fits(req.resources)) continue;

            var score: i64 = 0;
            // Region affinity
            if (node.region == req.preferred_region) score += 200;
            // Owner priority on own hardware (processing.md)
            if (req.is_owner_priority and node.owner == req.requester) score += 500;
            // Reputation weight
            score += @as(i64, node.reputation);

            // Data locality: count required BuddyBlocks already present on this cluster.
            var local_hits: u32 = 0;
            for (req.required_blocks) |bh| {
                if (self.directory.blocks.getPtr(bh)) |rec| {
                    if (rec.hasReplicaOn(node.id)) local_hits += 1;
                }
            }
            score += @as(i64, local_hits) * 300;

            if (best == null or score > best.?.score) {
                best = .{
                    .workload_id = req.id,
                    .cluster_id = node.id,
                    .region = node.region,
                    .local_block_hits = local_hits,
                    .score = score,
                };
            }
        }

        const chosen = best orelse return error.NoEligibleCluster;
        const chosen_node = self.clusters.getPtr(chosen.cluster_id).?;
        _ = chosen_node.free.subtract(req.resources);
        return chosen;
    }

    pub fn releaseWorkload(self: *Orchestrator, cluster_id: t.ClusterId, resources: t.ResourceCapacity) !void {
        const node = self.clusters.getPtr(cluster_id) orelse return error.UnknownCluster;
        node.free.add(resources);
    }

    /// Record completed resource usage for batched settlement in Evolution.
    pub fn recordUsage(self: *Orchestrator, receipt: t.UsageReceipt) !void {
        try self.pending_receipts.append(self.allocator, receipt);
    }

    /// Drain buffered usage receipts as a batch ready to submit to Evolution.
    pub fn drainSettlementBatch(self: *Orchestrator, max_items: usize) ![]t.UsageReceipt {
        const count = @min(max_items, self.pending_receipts.items.len);
        const batch = try self.allocator.dupe(t.UsageReceipt, self.pending_receipts.items[0..count]);
        if (count < self.pending_receipts.items.len) {
            std.mem.copyForwards(t.UsageReceipt, self.pending_receipts.items[0 .. self.pending_receipts.items.len - count], self.pending_receipts.items[count..]);
        }
        self.pending_receipts.items.len -= count;
        return batch;
    }
};
