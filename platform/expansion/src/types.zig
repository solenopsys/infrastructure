const std = @import("std");

pub const BlockHash = [32]u8;
pub const ClusterId = u64;
pub const RegionId = u16;
pub const AccountId = u64;
pub const Epoch = u64;

pub const NodeStatus = enum(u8) {
    online,
    degraded,
    offline,
};

pub const VisibilityPolicy = enum(u8) {
    /// Replicable to any region globally.
    public_global,
    /// Replicas must stay within the owner's/origin region.
    regional_only,
    /// Only clusters owned by `owner` may hold copies.
    private_owner,
};

pub const ResourceCapacity = struct {
    cpu_millis: u32 = 0,
    ram_mib: u32 = 0,
    disk_gib: u32 = 0,
    bandwidth_mbps: u32 = 0,

    pub fn fits(self: ResourceCapacity, req: ResourceCapacity) bool {
        return self.cpu_millis >= req.cpu_millis and
            self.ram_mib >= req.ram_mib and
            self.disk_gib >= req.disk_gib and
            self.bandwidth_mbps >= req.bandwidth_mbps;
    }

    pub fn subtract(self: *ResourceCapacity, req: ResourceCapacity) bool {
        if (!self.fits(req)) return false;
        self.cpu_millis -= req.cpu_millis;
        self.ram_mib -= req.ram_mib;
        self.disk_gib -= req.disk_gib;
        self.bandwidth_mbps -= req.bandwidth_mbps;
        return true;
    }

    pub fn add(self: *ResourceCapacity, req: ResourceCapacity) void {
        self.cpu_millis += req.cpu_millis;
        self.ram_mib += req.ram_mib;
        self.disk_gib += req.disk_gib;
        self.bandwidth_mbps += req.bandwidth_mbps;
    }
};

pub const ClusterNode = struct {
    id: ClusterId,
    region: RegionId,
    owner: AccountId,
    total: ResourceCapacity,
    free: ResourceCapacity,
    /// Trust/reputation score in [0..1000], updated from verified block serves.
    reputation: u16 = 500,
    status: NodeStatus = .online,
    last_heartbeat_ms: u64 = 0,
};

pub const ReplicaInfo = struct {
    cluster_id: ClusterId,
    epoch: Epoch,
    verified_serves: u64 = 0,
    failed_serves: u64 = 0,
};

pub const CopyCommand = struct {
    block: BlockHash,
    from_cluster: ClusterId,
    to_cluster: ClusterId,
    epoch: Epoch,
};

pub const WorkloadRequest = struct {
    id: u64,
    requester: AccountId,
    preferred_region: RegionId,
    resources: ResourceCapacity,
    required_blocks: []const BlockHash = &.{},
    /// Owner workloads receive priority on clusters owned by `requester`.
    is_owner_priority: bool = false,
};

pub const PlacementDecision = struct {
    workload_id: u64,
    cluster_id: ClusterId,
    region: RegionId,
    local_block_hits: u32,
    score: i64,
};

/// Resource consumption record batched by Expansion for settlement in Evolution.
pub const UsageReceipt = struct {
    provider: AccountId,
    consumer: AccountId,
    cluster_id: ClusterId,
    cpu_millis_sec: u64,
    storage_gib_hours: u64,
    egress_mib: u64,
    epoch: Epoch,
};
