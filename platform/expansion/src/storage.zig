const std = @import("std");
const db = @import("behemoth");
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
    public_replicas: ?db.KV = null,
    owned_store: ?*db.Store = null,
    blocks: std.AutoHashMapUnmanaged(t.BlockHash, BlockRecord) = .empty,

    pub fn init(allocator: std.mem.Allocator) BlockDirectory {
        return .{ .allocator = allocator };
    }

    /// Use an external Behemoth volume and optionally recover a published snapshot.
    /// The caller owns the store and publishes the new snapshot after flushing.
    pub fn open(allocator: std.mem.Allocator, store: *db.Store, snapshot: ?db.Hash) !BlockDirectory {
        var self = init(allocator);
        errdefer self.deinit();
        if (snapshot) |head| {
            if (db.KV.open(store, head)) |tree| {
                self.public_replicas = tree;
                _ = try tree.scan(.{}, &self, restore);
            } else |_| {
                const legacy = try db.IndexedTable.open(store, head);
                self.public_replicas = try db.KV.create(store, .{});
                _ = try legacy.scan(.{ .select = &.{ 1, 2, 3, 4, 5, 6 } }, &self, restoreLegacy);
            }
        } else self.public_replicas = try db.KV.create(store, .{});
        return self;
    }

    // 0 + hash stores metadata, 1 + hash + cluster stores replicas,
    // 2 + cluster + hash is the reverse index, 3 + hash + region stores demand.
    fn restoreLegacy(ctx: ?*anyopaque, _: db.Table.Route, _: u64, row: []const db.Value) db.Error!bool {
        const self: *BlockDirectory = @ptrCast(@alignCast(ctx.?));
        if (row.len != 6 or row[0] != .bytes or row[0].bytes.len != 32) return error.BadFormat;
        for (row[1..]) |value| if (value != .uint) return error.BadFormat;
        const hash = row[0].bytes[0..32].*;
        const region = std.math.cast(u16, row[4].uint) orelse return error.BadFormat;
        const minimum = std.math.cast(u16, row[5].uint) orelse return error.BadFormat;
        if (self.blocks.getPtr(hash)) |rec| {
            if (rec.size_bytes != row[2].uint or rec.owner != row[3].uint or rec.origin_region != region or
                rec.min_replicas != minimum or rec.hasReplicaOn(row[1].uint)) return error.BadFormat;
            self.confirmReplica(hash, row[1].uint) catch return error.StorageFailure;
        } else {
            self.registerBlock(hash, row[2].uint, row[3].uint, region, row[1].uint, .public_global, minimum) catch return error.StorageFailure;
        }
        return true;
    }

    fn replicaKey(hash: t.BlockHash, cluster: u64) [41]u8 {
        var key: [41]u8 = undefined;
        key[0] = 1;
        @memcpy(key[1..33], &hash);
        std.mem.writeInt(u64, key[33..41], cluster, .big);
        return key;
    }

    fn reverseKey(hash: t.BlockHash, cluster: u64) [41]u8 {
        var key: [41]u8 = undefined;
        key[0] = 2;
        std.mem.writeInt(u64, key[1..9], cluster, .big);
        @memcpy(key[9..41], &hash);
        return key;
    }

    fn metadataKey(hash: t.BlockHash) [33]u8 {
        return .{0} ++ hash;
    }

    fn demandKey(hash: t.BlockHash, region: u16) [35]u8 {
        var key: [35]u8 = undefined;
        key[0] = 3;
        @memcpy(key[1..33], &hash);
        std.mem.writeInt(u16, key[33..35], region, .big);
        return key;
    }

    fn restore(ctx: ?*anyopaque, _: db.KV.Route, key: []const u8, value: []const u8) db.Error!bool {
        const self: *BlockDirectory = @ptrCast(@alignCast(ctx.?));
        if (key.len == 0) return error.BadFormat;
        switch (key[0]) {
            0 => {
                if (key.len != 33 or value.len != 29) return error.BadFormat;
                const hash = key[1..33].*;
                const visibility = std.enums.fromInt(t.VisibilityPolicy, value[20]) orelse return error.BadFormat;
                try self.blocks.put(self.allocator, hash, .{
                    .hash = hash,
                    .size_bytes = std.mem.readInt(u64, value[0..8], .big),
                    .owner = std.mem.readInt(u64, value[8..16], .big),
                    .origin_region = std.mem.readInt(u16, value[16..18], .big),
                    .min_replicas = std.mem.readInt(u16, value[18..20], .big),
                    .visibility = visibility,
                    .epoch = std.mem.readInt(u64, value[21..29], .big),
                });
            },
            1 => {
                if (key.len != 41 or value.len != 24) return error.BadFormat;
                const rec = self.blocks.getPtr(key[1..33].*) orelse return error.BadFormat;
                try rec.replicas.append(self.allocator, .{
                    .cluster_id = std.mem.readInt(u64, key[33..41], .big),
                    .epoch = std.mem.readInt(u64, value[0..8], .big),
                    .verified_serves = std.mem.readInt(u64, value[8..16], .big),
                    .failed_serves = std.mem.readInt(u64, value[16..24], .big),
                });
            },
            2 => if (key.len != 41 or value.len != 0) return error.BadFormat,
            3 => {
                if (key.len != 35 or value.len != 4) return error.BadFormat;
                const rec = self.blocks.getPtr(key[1..33].*) orelse return error.BadFormat;
                try rec.demand_by_region.put(self.allocator, std.mem.readInt(u16, key[33..35], .big), std.mem.readInt(u32, value[0..4], .big));
            },
            else => return error.BadFormat,
        }
        return true;
    }

    fn ensureStore(self: *BlockDirectory) !void {
        if (self.public_replicas != null) return;
        const store = try self.allocator.create(db.Store);
        errdefer self.allocator.destroy(store);
        store.* = db.Store.init(self.allocator);
        errdefer store.deinit();
        self.public_replicas = try db.KV.create(store, .{});
        self.owned_store = store;
    }

    fn metadata(rec: *const BlockRecord, epoch: u64) [29]u8 {
        var value: [29]u8 = undefined;
        std.mem.writeInt(u64, value[0..8], rec.size_bytes, .big);
        std.mem.writeInt(u64, value[8..16], rec.owner, .big);
        std.mem.writeInt(u16, value[16..18], rec.origin_region, .big);
        std.mem.writeInt(u16, value[18..20], rec.min_replicas, .big);
        value[20] = @backingInt(rec.visibility);
        std.mem.writeInt(u64, value[21..29], epoch, .big);
        return value;
    }

    fn replicaValue(replica: t.ReplicaInfo) [24]u8 {
        var value: [24]u8 = undefined;
        std.mem.writeInt(u64, value[0..8], replica.epoch, .big);
        std.mem.writeInt(u64, value[8..16], replica.verified_serves, .big);
        std.mem.writeInt(u64, value[16..24], replica.failed_serves, .big);
        return value;
    }

    fn record(self: *BlockDirectory, rec: *const BlockRecord, cluster: t.ClusterId, epoch: u64) !void {
        try self.ensureStore();
        const meta_key = metadataKey(rec.hash);
        const rep_key = replicaKey(rec.hash, cluster);
        const reverse = reverseKey(rec.hash, cluster);
        const meta = metadata(rec, epoch);
        const replica = replicaValue(.{ .cluster_id = cluster, .epoch = epoch });
        if (rec.visibility == .public_global) {
            try self.public_replicas.?.putBatch(&.{
                .{ .key = &meta_key, .value = &meta },
                .{ .key = &rep_key, .value = &replica },
                .{ .key = &reverse, .value = "" },
            });
        } else try self.public_replicas.?.putBatch(&.{
            .{ .key = &meta_key, .value = &meta },
            .{ .key = &rep_key, .value = &replica },
        });
    }

    pub fn withdrawReplica(self: *BlockDirectory, hash: t.BlockHash, cluster: t.ClusterId) !void {
        const rec = self.blocks.getPtr(hash) orelse return;
        for (rec.replicas.items, 0..) |replica, i| {
            if (replica.cluster_id != cluster) continue;
            const rep_key = replicaKey(hash, cluster);
            const reverse = reverseKey(hash, cluster);
            const meta_key = metadataKey(hash);
            const meta = metadata(rec, rec.epoch + 1);
            try self.public_replicas.?.applyBatch(&.{
                .{ .key = &rep_key, .value = null },
                .{ .key = &reverse, .value = null },
                .{ .key = &meta_key, .value = &meta },
            });
            _ = rec.replicas.swapRemove(i);
            rec.epoch += 1;
            return;
        }
    }

    pub fn deinit(self: *BlockDirectory) void {
        if (self.owned_store) |store| {
            store.deinit();
            self.allocator.destroy(store);
        }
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
        try self.blocks.ensureUnusedCapacity(self.allocator, 1);
        try self.record(&rec, initial_cluster, 1);
        self.blocks.putAssumeCapacity(hash, rec);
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
        try rec.replicas.ensureUnusedCapacity(self.allocator, 1);
        try self.record(rec, cluster_id, rec.epoch + 1);
        rec.epoch += 1;
        rec.replicas.appendAssumeCapacity(.{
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
        const demand = gop.value_ptr.* +| 1;
        const demand_key = demandKey(hash, requester_region);
        var encoded: [4]u8 = undefined;
        std.mem.writeInt(u32, &encoded, demand, .big);
        try self.public_replicas.?.put(&demand_key, &encoded);
        gop.value_ptr.* = demand;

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
                var updated = r.*;
                if (verified_ok) {
                    updated.verified_serves +|= 1;
                } else {
                    updated.failed_serves +|= 1;
                }
                const key = replicaKey(hash, cluster_id);
                const value = replicaValue(updated);
                try self.public_replicas.?.put(&key, &value);
                r.* = updated;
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
