# Behemoth Benchmarks — SmartWorkshop Workload Suite

> **Date:** 2026-12-29 · **Host CPU:** AMD Ryzen 7 8845H w/ Radeon 780M Graphics · **Unit & Integration Tests:** `111/111 PASS` + `4/4 Volume PASS` (zero memory leaks)

This report benchmarks **Behemoth's** algorithmic modules built for the **SmartWorkshop** multi-service workload (relational integrity, hierarchy/graph queries, interval scheduling, columnar time-series windows, full-text BM25 search, HNSW vector search, Buddy write-speed layers, and Mark-and-Sweep snapshot garbage collection) head-to-head against three reference storage engines:

- **Behemoth (Z, `ReleaseFast`)** — content-addressed SHA-256 Copy-on-Write Merkle-DAG storage engine (Row, Columnar, KV, `WriteSession`, `DeltaKV`, `BatchManifest`, Graph, Interval, Window, Block FTS BM25, HNSW Vector, Catalog Integrity & Snapshot GC).
- **SQLite 3.54.1 (C, `-O3`)** — `:memory:` B-Tree, Recursive CTEs, Window Functions (`ROW_NUMBER`), FTS5 BM25, and exact BLOB cosine scan.
- **SQL-Monster (`-O3`)** — SQLite with `stanchion` columnar virtual tables (`SQLITE_STORAGE_COLUMN`) and `sqlite-vec` `vec0` (`SQLITE_STORAGE_VECTOR`).
- **libmdbx (C, `-O3`)** — memory-mapped B+Tree KV engine (`MDBX_WRITEMAP | MDBX_SAFE_NOSYNC`) with manual prefix cursors.

---

## Visual Overview

### 1. Vector HNSW Search & Interval Booking Conflicts

![Vector HNSW Search and Booking Conflicts](charts/vector_and_intervals.svg)

- On **5k × 64-dim cosine top-10 search**, Behemoth's SIMD-accelerated HNSW (`30.85 ms`, **Recall@10 = 99.5%**) outperforms SQLite C exact scan (`53.93 ms`, **1.7× faster**) and closely matches SQL-Monster's `sqlite-vec` (`29.51 ms`).
- On **1,000 equipment booking conflict checks** across 50,000 schedule slots, Behemoth's descending index early-exit probe (`31.75 ms`) matches SQLite C (`32.95 ms`) after a **55× speedup** over ascending scans.

---

### 2. Columnar Telemetry Analytics & Window Functions

![Columnar Telemetry Analytics and Window Functions](charts/analytics_columnar.svg)

---

### 3. Core Transactional, Graph & Interval Operations (Log Scale)

![Core Operations](charts/core_operations.svg)

---

### 4. Bulk Ingestion & Full-Text BM25 Search (Log Scale)

![Ingestion and FTS](charts/ingestion_and_fts.svg)

- On **200 multilingual FTS BM25 AND queries** over 10,000 documents, Behemoth's `BHF2` Block Posting Lists (`32.08 ms`) are **327× faster** than Round 1 and **match/beat SQLite FTS5 C (`32.13 ms`)**!
- **Why bulk writes take longer in Behemoth:** Every block written by Behemoth (4 KiB–1 MiB) is cryptographically hashed with **SHA-256** to form an immutable, P2P-verifiable Merkle-DAG suitable for cross-cluster replication and zero-trust verification in Expansion/Evolution. SQLite, SQL-Monster, and libmdbx perform raw in-memory/mmap mutations without block hashing.

---

### 5. Algorithmic & Buddy Write-Speed Gains + Snapshot GC

![Optimizations and Snapshot GC](charts/optimizations_and_gc.svg)

- **Mark-and-Sweep Snapshot GC** across 200 CoW Catalog commits + TTL receipt rotation completed in **1.52 ms**, reclaiming **1857 superseded blocks (99.2%)** while keeping all live Catalog, Row, Column, KV, FTS, and HNSW snapshots intact.

---

## Buddy Write-Speed Architecture (Round 2 Results)

To eliminate CoW write amplification while preserving **strict Buddy power-of-two RAM ↔ Disk symmetry (`4 KiB .. 1 MiB`)** and immutable SHA-256 Merkle-DAG invariants, four universal engine layers were implemented:

1. **`BuddyBlockPool` + `WriteSession` (`src/storage/write_session.nz`)** — transactional in-place dirty-page mutation in Buddy RAM with class promotion, O(dirty) rollback, and bottom-up multi-threaded `seal()` publishing via zero-double-hash `Store.putPrehashedOwned`.
2. **`DeltaKV` (`src/catalog/delta.nz`)** — Buddy-backed mutable delta overlay with watermark backpressure, tombstones, transparent `Base ⊕ Delta` reads/scans, and single-snapshot `checkpoint()`.
3. **Block Posting Lists (`BHF2`, `src/query/fts.nz`) + `IndexedTable.Prepared` + Parallel `tree.writePages`** — packed 8-byte sorted posting blocks with rarest-term linear merge-intersection, cached snapshot/schema read handles, and 4-worker parallel B-tree leaf SHA-256 sealing.
4. **Coalesced `BatchManifest` Disk Flush (`DTBM0001`, `src/storage/revolution.nz`)** — packs up to 100 Buddy blocks under one checksummed 4 KiB manifest sector and flushes in a single sequential extent write (40× fewer disk writes and ~2× less disk overhead).

| Write-Speed Microbenchmark (B8) | Baseline (Serial / Naive CoW) | Optimized (Buddy + Parallel) | Speedup |
|---|---:|---:|---:|
| 1,000 single-key KV micro-writes (`KV.put` → `DeltaKV + checkpoint`) | 153.7 ms | **3.67 ms** | **41.8× faster** |
| 4 MiB Merkle-DAG Seal (1,024 × 4 KiB blocks: 1w → 4w `WriteSession`) | 34.94 ms | **11.82 ms** | **2.96× faster** |
| 200 FTS BM25 AND Queries (per-key postings → `BHF2` Block Postings) | 10492.5 ms | **32.08 ms** | **327× faster** |
| Persistent Volume Flush (40 × 4 KiB blocks) | 80 writes / 80 pages | **1 coalesced write / 41 pages** | **80× fewer writes** |

---

## Complete Results Table

| Benchmark | Behemoth (Z, ReleaseFast) | SQLite 3.54.1 (C, `-O3`) | SQL-Monster (Col/Vec, `-O3`) | libmdbx (C, `-O3`) |
|---|---:|---:|---:|---:|
| B1: 50k Relational Load | **1221.8 ms** | 34.60 ms | — | 30.31 ms |
| B1: 5k Point Lookups | **76.48 ms** | 2.31 ms | — | 2.13 ms |
| B1: 200 Indexed Range Scans | **373.7 ms** | 2.08 ms | — | 0.60 ms |
| B2: 20k Tree Load | **206.2 ms** | 7.08 ms | — | 6.54 ms |
| B2: 500 Ancestor Climbs | **44.13 ms** | 1.27 ms | — | 0.44 ms |
| B2: 50 Subtree BFS Traversals | **758.3 ms** | 12.79 ms | — | 1.45 ms |
| B3: 50k Schedule Slots Load | **599.2 ms** | 27.59 ms | — | 13.17 ms |
| B3: 1k Booking Conflict Checks | **31.75 ms** | 32.95 ms | — | 2.95 ms |
| B3: 100 Free-Gap Sweep-Lines | **91.72 ms** | 3.37 ms | — | 0.18 ms |
| B4: 100k Telemetry Load | **1822.3 ms** | 52.40 ms | 109.5 ms | — |
| B4: 100k Group Aggregation | **98.83 ms** | 20.46 ms | 29.18 ms | — |
| B4: Sliding Time Windows | **124.5 ms** | 16.52 ms | 14.22 ms | — |
| B4: Latest-Per-Key (50 devices) | **109.4 ms** | 55.47 ms | 59.82 ms | — |
| B5: 10k Multilingual FTS Index Build | **179.2 ms** | 18.13 ms | — | 18.50 ms |
| B5: 200 FTS BM25 AND Queries | **32.08 ms** | 32.13 ms | — | 11.83 ms |
| B6: 5k × 64d Vector Index Build | **6984.0 ms** | 1.68 ms | 17.32 ms | — |
| B6: 100 Top-10 Vector Search | **30.85 ms** | 53.93 ms | 29.51 ms | — |

- **Behemoth HNSW Recall@10:** `99.5%` (also supports 4× compact `u8` scalar quantization and tag pre-filtering)
- **Behemoth Snapshot GC (200 CoW commits):** `1.52 ms`, freed `1857` blocks (`99.2%`)
- **Raw machine-readable data:** [`results.json`](results.json)

---

## Reproducing Locally

```sh
# 1. Run all 111 Behemoth unit/E2E tests + 4 Volume BatchManifest crash-recovery tests
cd platform/behemoth
../../lang/Z/z build . test -Drevolution-abi-dir=../../libs/revolution-abi

# 2. Run Behemoth ReleaseFast SmartWorkshop & Buddy Write-Speed benchmark
../../lang/Z/z build . bench-smartworkshop

# 3. Run full 4-engine comparative suite & regenerate SVG charts + this README
python3 src/bench/compare/run_compare.py
```
