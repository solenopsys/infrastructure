# Expansion (Prototype)

Minimal Native Z prototype of the **Expansion** decentralized infrastructure layer (Distributed Storage + Network Orchestration).

## Implemented Scope

- [`src/types.nz`](src/types.nz): Core entities (`ClusterNode`, `ResourceCapacity`, `BlockHash`, `VisibilityPolicy`, `ReplicaInfo`, `WorkloadRequest`, `UsageReceipt`).
- [`src/storage.nz`](src/storage.nz): `BlockDirectory` with regional source lookup, client-verified serve reputation updates, demand-driven cascade replication (`1 → 2 → 4`), and failure-repair planning.
- [`src/orchestrator.nz`](src/orchestrator.nz): Cluster registry, heartbeat failure detector, Ray-style data-locality + owner-priority workload scheduler, and `UsageReceipt` batching for `Evolution` settlement.

## Running Tests

```bash
../../tools/Z/z build . test
```

## Public replica inventory

The orchestrator's `BlockDirectory` persists placement and statistics in a
Behemoth `KV` tree. Binary keys use prefixes for block metadata, hash and
cluster replicas, the reverse cluster-to-hash index, and per-region demand.
Replica values retain confirmed and failed serve counters. Metadata includes
visibility, size, owner, origin region, minimum replica count and epoch.

`registerBlock` records the initial placement. `confirmReplica` is idempotent,
`confirmPage` checks a page before confirmation, and `withdrawReplica` removes
one placement. A missing heartbeat affects donor selection independently of
physical placement. The reverse index includes only public blocks. Use
`locateSources` to select live donors and verify content against its hash.

`open` imports snapshots from the previous public-replica table. Publish the new
KV snapshot after a successful import so subsequent restarts use the tree.

`BlockDirectory.init` uses an in-memory store. For recovery, use
`BlockDirectory.open(allocator, store, null)` with a backed Behemoth store,
serialize writes, flush the store, and atomically publish
`directory.public_replicas.?.snapshot` in the owning catalog. Pass that snapshot
to `open` on restart. The volume must outlive the directory. Nodes register
their live endpoints separately after restart.
