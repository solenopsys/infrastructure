# Behemoth Columnar CSR Property Graph Benchmarks

> **Date:** 2026-12-29 · **Host CPU:** AMD Ryzen 7 8845H w/ Radeon 780M Graphics · **Graph Scale:** 50,000 nodes / 500,000 directed weighted edges + 20k-job bipartite PropertyGraph

Behemoth's **Columnar CSR Property Graph** (`src/graph/`) pairs **Behemoth Columnar `Table(.column)`** property storage with contiguous **bidirectional Compressed Sparse Row (CSR)** adjacency arrays (`CsrRel`), delivering cache-local O(1) neighbor slice lookups, linear sorted merge-intersections, and content-addressed snapshot persistence (`BHG1` / `BHPG`) — with zero Cypher/SQL interpreter overhead.

## Visual Comparison

### 1. Core Graph Algorithms (50k Nodes, 500k Edges)

![Graph Algorithms Comparison](charts/graph_algorithms.svg)

### 2. Columnar Graph Aggregations & Bipartite Projection (`job_finder` Workload)

![Graph Aggregations Comparison](charts/graph_aggregations.svg)

## Complete Results Table

| Graph Benchmark | Behemoth CSR (Z) | SQLite 3.54.1 (C) | libmdbx (C) | Speedup vs SQLite | Speedup vs libmdbx |
|---|---:|---:|---:|---:|---:|
| G1: Build Graph (50k nodes, 500k edges) | **39.78 ms** | 479.6 ms | 519.2 ms | **12.1×** | **13.1×** |
| G2: 2,000 2-Hop Ego Subgraphs (w ≥ 0.6) | **14.94 ms** | 33.56 ms | 22.33 ms | **2.2×** | **1.5×** |
| G3: 500 Bidirectional Shortest Paths | **13.21 ms** | 40.94 ms | 45.72 ms | **3.1×** | **3.5×** |
| G4: PageRank (20 iterations, 500k edges) | **35.83 ms** | 555.3 ms | 252.3 ms | **15.5×** | **7.0×** |
| G5a: Weakly Connected Components (WCC) | **6.37 ms** | — | — | — | — |
| G5b: Label Propagation Communities (10 iters) | **98.71 ms** | — | — | — | — |
| G6: 500 Adamic-Adar Top-10 Similarity | **18.84 ms** | 20.71 ms | 8.50 ms | **1.1×** | **0.5×** |
| G7: Exact Triangle Count (50k V, 500k E) | **79.35 ms** | — | — | — | — |
| G8a: Columnar Skill Demand (`AVG(score)`) | **4.05 ms** | 9.19 ms | — | **2.3×** | — |
| G8b: 2-Hop Bipartite Projection (`Company × Skill`) | **2.69 ms** | 13.70 ms | — | **5.1×** | — |

- **Exact Triangles Counted (G7):** `135123` in `79.35 ms`
- **Raw Data:** [`graph_results.json`](graph_results.json)

## Applied Capabilities Verified (E2E Tests)

- **Orbit (`ico-graph`) workload** (`src/workloads/graph_demos.nz`): trust-weighted verified shortest paths (`min_weight`), Adamic-Adar similar targets with shared-project evidence, local k-hop ego subgraphs, Personalized PageRank target prioritization, community detection (LPA), research-gap detection (`findGaps`), and full `PropertyGraph.save/open` round-trip.
- **Job-Finder workload** (`src/workloads/graph_demos.nz`): columnar projection pushdown `aggregateByNeighbor` (`COUNT`, `AVG(score)`, `MIN`, `MAX` filtered on `geo_allowed` + `remote`), 2-hop `bipartiteProjection` (`Company -> Job -> Skill`), and Jaccard similar companies by tech stack.

## Reproducing Locally

```sh
cd platform/behemoth
../../lang/Z/z build . test
../../lang/Z/z build . bench-graph
python3 src/bench/compare/run_graph_compare.py
```
