# Expansion (Prototype)

Minimal Zig 0.17 prototype of the **Expansion** decentralized infrastructure layer (Distributed Storage + Network Orchestration).

## Implemented Scope

- [`src/types.zig`](src/types.zig): Core entities (`ClusterNode`, `ResourceCapacity`, `BlockHash`, `VisibilityPolicy`, `ReplicaInfo`, `WorkloadRequest`, `UsageReceipt`).
- [`src/storage.zig`](src/storage.zig): `BlockDirectory` with regional source lookup, client-verified serve reputation updates, demand-driven cascade replication (`1 → 2 → 4`), and failure-repair planning.
- [`src/orchestrator.zig`](src/orchestrator.zig): Cluster registry, heartbeat failure detector, Ray-style data-locality + owner-priority workload scheduler, and `UsageReceipt` batching for `Evolution` settlement.

## Running Tests

```bash
zig build test
```

## Public replica inventory

The orchestrator's `BlockDirectory` records each public placement in a Behemoth
`IndexedTable`. The primary key is the full 32-byte block hash plus the 64-bit
cluster ID. The `by_cluster` index reverses the order. A cluster is the scheduling
unit and may contain multiple physical machines. Rows also retain the block size,
owner, origin region and minimum replica count.

`registerBlock` records the initial placement. `confirmReplica` is idempotent,
`confirmPage` checks the page before confirmation, and `withdrawReplica` removes
one placement. A missing heartbeat affects donor selection independently of
physical placement. Private and regional records stay outside the public table.
The inventory describes reported locations. Use `locateSources` to select live
donors and verify content against its hash.

`BlockDirectory.init` uses an in-memory store. For recovery, use
`BlockDirectory.open(allocator, store, null)` with a backed Behemoth store,
serialize writes, flush the store, and atomically publish
`directory.public_replicas.?.snapshot` in the owning catalog. Pass that snapshot
to `open` on restart. The volume must outlive the directory. Nodes register
their live endpoints separately after restart.
