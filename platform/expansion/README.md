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
