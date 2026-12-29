# Behemoth

The public [Zig API](src/root.nz) operates on immutable snapshots of Table, KV and Column data. Queries are typed objects. Applications supply access predicates and hold the catalog's single writer while publishing. Code that stages a write must wait for a successful commit before exposing its result. If another transaction has committed on the same base, discard the stale result and retry from a fresh view.

## Running tests

Run Z from this directory. The first command runs the engine tests in memory. The second adds the Buddy adapter, Linux file-backed integration tests and Revolution volume recovery tests.

```sh
../../tools/Z/z build . test
../../tools/Z/z build . test -Dbuddy-dir=../buddy -Drevolution-abi-dir=../../libs/revolution-abi --summary all
```

Append `-Doptimize=ReleaseSafe` to check the optimized build. See the [linked Behemoth routines](../../rutines/behemoth/README.md) for the Detonation, VSR and QEMU test commands.

## Operations

- [Report](src/query/report.nz) v1 supports filtered scans, chains of indexed joins and multiple consumers of an intermediate table. Use `runAll` for multiple aggregate outputs. `encode` and `decode` exchange versioned JSON. Supply an arena to `decode` and keep it alive through execution. `restrict` applies mandatory source predicates to each scan. See [Usage](src/workloads/usage.nz) and its [integration tests](src/tests/reports.nz).
- [Catalog](src/catalog/catalog.nz) accepts a directory head or a [Volume](src/storage/revolution.nz) head. One owner serializes publications. After an ambiguous commit, recover the volume before issuing another command. [executeOnce](src/catalog/once.nz) commits the application changes and a replay receipt in one catalog transaction.
- [IndexedTable](src/table/indexed.nz) supports nested boolean filters, ordered pages with totals, per-field conflict rules and an ordered patch returning the changed row. Keep required visibility predicates in `where`. A nested `filter` is combined with them by conjunction.
- [GroupQuery](src/query/group.nz) aggregates a scan, join or concurrent local scans. Min/max can return another field from the winning row. Equal values retain the first row in scan order. Parallel grouping merges exact distinct sets and sums with counts before applying group predicates and pagination. Use `runExchange` to repartition by join keys and group keys in the local process. [Budget](src/query/budget.nz) supports allocation limits and optional temporary file mappings for exact distinct, sorting and join state. File-backed pages remain subject to the OS page cache.
- [KV](src/kv/kv.nz) distinguishes a missing key from an empty value in compareExchange. [Expiring](src/kv/expiring.nz) and [ChunkFiles](src/kv/files.nz) each require their own dedicated KV entity. Supply timestamps in milliseconds. A value expires when now reaches its deadline. ChunkFiles preserves ordered and repeated chunks. Removing the last reference removes the logical key. Historical snapshots still retain their data.
- [Column groups](src/entities/column_group.nz) store optional BHZ1 bounds for signed and unsigned integer fields. Readers accept older groups without the trailer. Upgrade readers before writing the new format. [Archive](src/catalog/archive.nz) requires a common catalog, tenant, module, matching schemas, a single stable primary key, an integer timestamp and a dedicated receipts KV in the source store. Retain receipts through the retry period.
- Table.summarizeAdaptive, KV.countAdaptive and GroupQuery.runParallel split existing tree pages and column groups among local workers. The caller keeps the source store immutable during execution. The worker count can vary between scans of one snapshot. `Table.summarizeWeighted` trades extra metadata reads for a lower peak row count per worker. The [fragment protocol](../../rutines/behemoth/src/fragment.zig) runs a separate count and sum over one immutable uint block on a remote Runtime.

## Workload checks

Numbers correspond to the integration scenarios in DATA_WORKLOADS.md. The tests use deterministic engine fixtures. They do not invoke production services.

| Cases | Tests | Assertions |
|---|---|---|
| 01, 02, 05–13, 17, 18 | [Reports](src/tests/reports.nz), [records](src/tests/records.nz), [orders](src/tests/catalog.nz) | Visibility, outer joins, merge policies, inclusive network ranges, composite uniqueness, tags, claims, first/last rows, hierarchical joins, votes, billing |
| 03, 04, 16, 17 | [Analytics](src/tests/analytics.nz) | Pruning, bucket boundaries, cross-worker distinct and weighted mean, archive replay and rollback |
| 14, 15 | [KV](src/tests/kv.nz) | Expiry, prefix cleanup, stale consumers, binary keys, shared chunks and old snapshots |
| 19, 20 | [Catalog](src/tests/catalog.nz), [Buddy](src/tests/buddy.nz), [plan validation](src/query/report.nz) | Failed publication, schema changes, index updates, reopening durable roots and invalid references |
| Disk and memory | [Buddy](src/tests/buddy.nz) | Failed flush, restart, repeat archive request, consumed token and a streaming column scan with a 128 KiB read allocator. The Buddy device and its address map are allocated separately. |
| SmartWorkshop E2E | [SmartWorkshop](src/workloads/smartworkshop.nz) | Graph/hierarchy traversal, interval scheduling conflicts & free gaps, streaming window/top-K, persistent BM25 full-text search, HNSW vector search, multi-level FK/TTL integrity, and Mark-and-Sweep snapshot GC. |

## Benchmarks

- [SmartWorkshop Comparative Benchmarks Report](benchmarks/README.md) — embedded SVG charts comparing Behemoth (`ReleaseFast`) against SQLite 3.54.1 C, SQL-Monster (Columnar `stanchion` + Vector `vec0`), and `libmdbx`.
- [Columnar CSR Property Graph Benchmarks](benchmarks/GRAPH_BENCHMARKS.md) — embedded SVG charts comparing Behemoth Columnar CSR PropertyGraph (50k nodes, 500k edges + Job-Finder bipartite aggregations) against SQLite 3.54.1 C and `libmdbx`.
