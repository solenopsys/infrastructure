const std = @import("std");
pub const types = @import("types.zig");
pub const storage = @import("storage.zig");
pub const orchestrator = @import("orchestrator.zig");
pub const rutines = @import("rutines.zig");

test {
    _ = rutines;
}

test "Expansion: cascade replication (1 -> 2 -> 4), reputation, failure repair, and locality scheduling" {
    const gpa = std.testing.allocator;
    var orch = orchestrator.Orchestrator.init(gpa);
    defer orch.deinit();

    // Register 4 clusters in Region 1 (EU) and 1 in Region 2 (APAC).
    for ([_]types.ClusterNode{
        .{ .id = 1, .region = 1, .owner = 100, .total = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .free = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .last_heartbeat_ms = 1000 },
        .{ .id = 2, .region = 1, .owner = 200, .total = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .free = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .last_heartbeat_ms = 1000 },
        .{ .id = 3, .region = 1, .owner = 300, .total = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .free = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .last_heartbeat_ms = 1000 },
        .{ .id = 4, .region = 1, .owner = 400, .total = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .free = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .last_heartbeat_ms = 1000 },
        .{ .id = 5, .region = 2, .owner = 500, .total = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .free = .{ .cpu_millis = 8000, .ram_mib = 16384, .disk_gib = 500 }, .last_heartbeat_ms = 1000 },
    }) |node| {
        try orch.registerCluster(node);
    }

    const block_a: types.BlockHash = @splat(0xaa);
    try orch.directory.registerBlock(block_a, 4 * 1024 * 1024, 100, 1, 1, .public_global, 2);

    // 1. Simulate demand spike in Region 1 -> locateSources records demand.
    for (0..5) |_| {
        var srcs: std.ArrayList(storage.BlockSource) = .empty;
        defer srcs.deinit(gpa);
        try orch.directory.locateSources(block_a, 1, &orch.clusters, &srcs);
        try std.testing.expectEqual(@as(usize, 1), srcs.items.len);
        try std.testing.expectEqual(@as(types.ClusterId, 1), srcs.items[0].cluster_id);
    }

    // 2. Cascade wave 1: 1 donor -> 1 copy (total 2 replicas).
    var cmds: std.ArrayList(types.CopyCommand) = .empty;
    defer cmds.deinit(gpa);
    try orch.directory.planCascadeWave(block_a, 1, 3, &orch.clusters, &cmds);
    try std.testing.expectEqual(@as(usize, 1), cmds.items.len);
    try orch.directory.confirmReplica(block_a, cmds.items[0].to_cluster);

    // 3. Cascade wave 2: 2 donors -> 2 copies (total 4 replicas).
    cmds.clearRetainingCapacity();
    try orch.directory.planCascadeWave(block_a, 1, 3, &orch.clusters, &cmds);
    try std.testing.expectEqual(@as(usize, 2), cmds.items.len);
    for (cmds.items) |c| try orch.directory.confirmReplica(block_a, c.to_cluster);

    // 4. Reputation penalty on failed serve lowers node priority.
    try orch.directory.recordServeOutcome(block_a, 1, false, &orch.clusters);
    try std.testing.expectEqual(@as(u16, 450), orch.clusters.get(1).?.reputation);

    // 5. Data-locality + owner-priority scheduling picks cluster 1 for owner 100.
    const decision = try orch.scheduleWorkload(.{
        .id = 1,
        .requester = 100,
        .preferred_region = 1,
        .resources = .{ .cpu_millis = 2000, .ram_mib = 1024, .disk_gib = 10 },
        .required_blocks = &.{block_a},
        .is_owner_priority = true,
    });
    try std.testing.expectEqual(@as(types.ClusterId, 1), decision.cluster_id);
    try std.testing.expectEqual(@as(u32, 1), decision.local_block_hits);

    // 6. Failure detection & anti-entropy repair for private block.
    const block_b: types.BlockHash = @splat(0xbb);
    try orch.directory.registerBlock(block_b, 1024, 200, 1, 2, .regional_only, 2);
    try orch.heartbeat(2, 20_000);
    try orch.heartbeat(3, 20_000);
    const dead = orch.sweepDeadClusters(20_000);
    try std.testing.expectEqual(@as(u32, 3), dead);

    cmds.clearRetainingCapacity();
    try orch.directory.planFailureRepair(&orch.clusters, &cmds);
    try std.testing.expect(cmds.items.len >= 1);

    // 7. Settlement batching to Evolution.
    try orch.recordUsage(.{
        .provider = 200,
        .consumer = 100,
        .cluster_id = 2,
        .cpu_millis_sec = 4000,
        .storage_gib_hours = 1,
        .egress_mib = 128,
        .epoch = 1,
    });
    const batch = try orch.drainSettlementBatch(10);
    defer gpa.free(batch);
    try std.testing.expectEqual(@as(usize, 1), batch.len);
    try std.testing.expectEqual(@as(usize, 0), orch.pending_receipts.items.len);
}

test "Expansion verifies ciphertext and placement before replica confirmation" {
    const sec = @import("rutineset").security;
    var dir = storage.BlockDirectory.init(std.testing.allocator);
    defer dir.deinit();
    const p = sec.Protection{ .mode = .cluster, .epoch = 1, .key = sec.hash("secret"), .resource = sec.hash("resource") };
    var page: [4096]u8 = @splat(1);
    _ = try p.encryptBlock(&page, @splat(1));
    const id = sec.hash(&page);
    try dir.registerBlock(id, 4096, 1, 2, 3, .regional_only, 2);
    var node = types.ClusterNode{ .id = 4, .region = 1, .owner = 1, .total = .{}, .free = .{} };
    try std.testing.expectError(error.PlacementDenied, dir.confirmPage(id, &page, node));
    node.region = 2;
    page[90] ^= 1;
    try std.testing.expectError(error.InvalidBlock, dir.confirmPage(id, &page, node));
    page[90] ^= 1;
    try dir.confirmPage(id, &page, node);
    try std.testing.expect(dir.blocks.getPtr(id).?.hasReplicaOn(4));
}

test "public inventory survives reopen and tracks individual replicas only" {
    const db = @import("behemoth");
    const allocator = std.testing.allocator;
    var store = db.Store.init(allocator);
    defer store.deinit();
    var dir = try storage.BlockDirectory.open(allocator, &store, null);
    defer dir.deinit();
    const hash: types.BlockHash = @splat(0x81);
    try dir.registerBlock(hash, 4096, 7, 3, 11, .public_global, 2);
    try dir.confirmReplica(hash, 12);
    var nodes: std.AutoHashMapUnmanaged(types.ClusterId, types.ClusterNode) = .empty;
    defer nodes.deinit(allocator);
    var sources: std.ArrayList(storage.BlockSource) = .empty;
    defer sources.deinit(allocator);
    try dir.locateSources(hash, 3, &nodes, &sources);
    try dir.recordServeOutcome(hash, 11, true, &nodes);
    try dir.recordServeOutcome(hash, 11, false, &nodes);
    const snapshot = dir.public_replicas.?.snapshot;
    try dir.confirmReplica(hash, 12);
    try dir.registerBlock(@splat(1), 4096, 7, 3, 11, .private_owner, 2);
    try dir.confirmReplica(@splat(1), 12);
    try dir.registerBlock(@splat(2), 4096, 7, 3, 11, .regional_only, 1);
    var all_records = try storage.BlockDirectory.open(allocator, &store, dir.public_replicas.?.snapshot);
    defer all_records.deinit();
    try std.testing.expectEqual(3, all_records.blocks.count());
    try std.testing.expectEqual(types.VisibilityPolicy.private_owner, all_records.blocks.get(@splat(1)).?.visibility);
    try std.testing.expectEqual(types.VisibilityPolicy.regional_only, all_records.blocks.get(@splat(2)).?.visibility);
    var restored = try storage.BlockDirectory.open(allocator, &store, snapshot);
    defer restored.deinit();
    try std.testing.expectEqual(1, restored.blocks.count());
    try std.testing.expectEqual(2, restored.blocks.get(hash).?.replicas.items.len);
    const record = restored.blocks.get(hash).?;
    try std.testing.expectEqual(1, record.demand_by_region.get(3).?);
    for (record.replicas.items) |replica| {
        if (replica.cluster_id == 11) {
            try std.testing.expectEqual(1, replica.verified_serves);
            try std.testing.expectEqual(1, replica.failed_serves);
        }
    }
    try restored.withdrawReplica(hash, 11);
    try restored.withdrawReplica(hash, 11);
    var current = try storage.BlockDirectory.open(allocator, &store, restored.public_replicas.?.snapshot);
    defer current.deinit();
    try std.testing.expect(!current.blocks.get(hash).?.hasReplicaOn(11));
    try std.testing.expect(current.blocks.get(hash).?.hasReplicaOn(12));
}

test "legacy public table is imported into the KV tree" {
    const db = @import("behemoth");
    const allocator = std.testing.allocator;
    var store = db.Store.init(allocator);
    defer store.deinit();
    var old = try db.IndexedTable.create(&store, .{
        .table = .{ .partition_width = 512 },
        .primary_key = &.{ .{ .field = 1 }, .{ .field = 2 } },
    }, &.{
        .{ .id = 1, .name = "block_hash", .kind = .bytes },
        .{ .id = 2, .name = "cluster_id", .kind = .uint },
        .{ .id = 3, .name = "size_bytes", .kind = .uint },
        .{ .id = 4, .name = "owner", .kind = .uint },
        .{ .id = 5, .name = "origin_region", .kind = .uint },
        .{ .id = 6, .name = "min_replicas", .kind = .uint },
    });
    const hash: types.BlockHash = @splat(42);
    try old.putBatch(&.{
        .{ .values = &.{ .{ .bytes = &hash }, .{ .uint = 1 }, .{ .uint = 4096 }, .{ .uint = 7 }, .{ .uint = 3 }, .{ .uint = 2 } } },
        .{ .values = &.{ .{ .bytes = &hash }, .{ .uint = 2 }, .{ .uint = 4096 }, .{ .uint = 7 }, .{ .uint = 3 }, .{ .uint = 2 } } },
    });
    var migrated = try storage.BlockDirectory.open(allocator, &store, old.snapshot);
    defer migrated.deinit();
    try std.testing.expectEqual(2, migrated.blocks.get(hash).?.replicas.items.len);
    var reopened = try storage.BlockDirectory.open(allocator, &store, migrated.public_replicas.?.snapshot);
    defer reopened.deinit();
    try std.testing.expectEqual(2, reopened.blocks.get(hash).?.replicas.items.len);
}
