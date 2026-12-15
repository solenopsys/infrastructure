# Behemoth

The public [Zig API](src/root.zig) operates on immutable snapshots of Table, KV and Column data. Queries are typed objects. Applications supply access predicates and hold the catalog's single writer while publishing. Code that stages a write must wait for a successful commit before exposing its result. If another transaction has committed on the same base, discard the stale result and retry from a fresh view.

## Running tests

Use Zig 0.17.0 from this directory. The first command runs the engine tests in memory. The second adds the Buddy adapter, Linux file-backed integration tests and the Revolution volume header test.

```sh
zig build test
zig build test -Dbuddy-dir=../buddy -Drevolution-abi-dir=../../libs/revolution-abi --summary all
```

Append `-Doptimize=ReleaseSafe` to check the optimized build. The optional Detonation replication test runs from `platform/detonation` with `zig build test-vsr-kv -Dvsr-kv=true`.

## Operations

- [Report](src/query/report.zig) v1 accepts a filtered scan or two inputs and an indexed join followed by aggregation. A self-join can reuse one input. Field aliases distinguish overlapping source IDs. See [Usage](src/tests/reports.zig) for a complete plan. The API accepts Zig values directly. A JSON wire decoder and arbitrary chains of joins are outside v1.
- [IndexedTable](src/table/indexed.zig) supports nested boolean filters, ordered pages with totals, per-field conflict rules and an ordered patch returning the changed row. Keep required visibility predicates in `where`. A nested `filter` is combined with them by conjunction.
- [GroupQuery](src/query/group.zig) aggregates a scan, join or concurrent local scans. Min/max can return another field from the winning row. Equal values retain the first row in scan order. Parallel grouping merges exact distinct sets and sums with counts before applying group predicates and pagination. Distinct sets and sorting use RAM.
- [KV](src/kv/kv.zig) distinguishes a missing key from an empty value in compareExchange. [Expiring](src/kv/expiring.zig) and [ChunkFiles](src/kv/files.zig) each require their own dedicated KV entity. Supply timestamps in milliseconds. A value expires when now reaches its deadline. ChunkFiles preserves ordered and repeated chunks. Removing the last reference removes the logical key. Historical snapshots still retain their data.
- [Column groups](src/entities/column_group.zig) store optional BHZ1 bounds for signed and unsigned integer fields. Readers accept older groups without the trailer. Upgrade readers before writing the new format. [Archive](src/catalog/archive.zig) requires a common catalog, tenant, module, matching schemas, a single stable primary key, an integer timestamp and a dedicated receipts KV in the source store. Retain receipts through the retry period.
- Table.summarizeAdaptive, KV.countAdaptive and GroupQuery.runParallel split existing tree pages and column groups among local workers. The caller keeps the source store immutable during execution. The worker count can vary between scans of one snapshot. These paths use local threads. Remote routing and execution through Revolution RutineSet are separate work.

## Workload checks

Numbers correspond to the integration scenarios in DATA_WORKLOADS.md. The tests use deterministic engine fixtures. They do not invoke production services.

| Cases | Tests | Assertions |
|---|---|---|
| 01, 02, 05–13, 17, 18 | [Reports](src/tests/reports.zig), [records](src/tests/records.zig), [orders](src/tests/catalog.zig) | Visibility, outer joins, merge policies, inclusive network ranges, composite uniqueness, tags, claims, first/last rows, hierarchical joins, votes, billing |
| 03, 04, 16, 17 | [Analytics](src/tests/analytics.zig) | Pruning, bucket boundaries, cross-worker distinct and weighted mean, archive replay and rollback |
| 14, 15 | [KV](src/tests/kv.zig) | Expiry, prefix cleanup, stale consumers, binary keys, shared chunks and old snapshots |
| 19, 20 | [Catalog](src/tests/catalog.zig), [Buddy](src/tests/buddy.zig), [plan validation](src/query/report.zig) | Failed publication, schema changes, index updates, reopening durable roots and invalid references |
| Disk and memory | [Buddy](src/tests/buddy.zig) | Failed flush, restart, repeat archive request, consumed token and a streaming column scan with a 128 KiB read allocator. The Buddy device and its address map are allocated separately. |
