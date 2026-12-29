#!/usr/bin/env python3
"""Head-to-head Columnar CSR Property Graph benchmark runner & English SVG report generator:
Behemoth CSR PropertyGraph (ReleaseFast) vs SQLite 3.54.1 C (-O3) vs libmdbx (-O3).
"""
from __future__ import annotations

import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import generate_report as gr

BEHEMOTH_DIR = HERE.parents[2]
INFRA_DIR = BEHEMOTH_DIR.parents[1]
RD_DIR = Path("/home/alexstorm/distrib/business/rd")
OUT_DIR = Path("/tmp/behemoth-compare-bin")
OUT_DIR.mkdir(parents=True, exist_ok=True)
BENCH_DIR = BEHEMOTH_DIR / "benchmarks"
CHARTS_DIR = BENCH_DIR / "charts"
CHARTS_DIR.mkdir(parents=True, exist_ok=True)


def run_cmd(cmd, cwd=None):
    res = subprocess.run(cmd, cwd=cwd, text=True, capture_output=True)
    if res.returncode != 0:
        print(f"FAILED: {' '.join(map(str, cmd))}", file=sys.stderr)
        print(res.stdout, file=sys.stderr)
        print(res.stderr, file=sys.stderr)
        sys.exit(res.returncode)
    return res.stdout


def extract_json(stdout):
    for line in stdout.splitlines():
        if line.startswith("BENCH_JSON:"):
            return json.loads(line[len("BENCH_JSON:"):])
    raise RuntimeError(f"No BENCH_JSON in output:\n{stdout}")


def main():
    results = {}

    print("-> Building & running Behemoth CSR PropertyGraph (ReleaseFast)...")
    run_cmd([str(INFRA_DIR / "lang/Z/z"), "build", ".", "bench-graph"], cwd=BEHEMOTH_DIR)
    behemoth_bin = BEHEMOTH_DIR / "zig-out/z/bench-graph"
    results["behemoth"] = extract_json(run_cmd([str(behemoth_bin)]))

    print("-> Compiling & running SQLite 3.54.1 C Graph (-O3)...")
    sq_bin = OUT_DIR / "sqlite_graph_bench"
    run_cmd(["gcc", "-O3", str(HERE / "sqlite_graph_bench.c"), "-lsqlite3", "-lm", "-o", str(sq_bin)])
    results["sqlite3"] = extract_json(run_cmd([str(sq_bin)]))

    mdbx_obj = RD_DIR / "libmdbx/mdbx-static.o"
    if mdbx_obj.exists():
        print("-> Compiling & running libmdbx Graph (-O3)...")
        mx_bin = OUT_DIR / "mdbx_graph_bench"
        run_cmd([
            "gcc", "-O3", "-no-pie",
            f"-I{RD_DIR / 'libmdbx'}",
            str(HERE / "mdbx_graph_bench.c"),
            str(mdbx_obj),
            "-lpthread", "-lm",
            "-o", str(mx_bin),
        ])
        results["libmdbx"] = extract_json(run_cmd([str(mx_bin)]))

    (BENCH_DIR / "graph_results.json").write_text(json.dumps(results, indent=2) + "\n")

    # SVG 1: Core Graph Algorithms (50k nodes, 500k edges) — log10 scale
    algo_rows = gr.collect_rows(
        results,
        [
            ("G1: Build 50k V / 500k E", "g1_build_us"),
            ("G2: 2,000 2-Hop Ego Graphs", "g2_ego_us"),
            ("G3: 500 Bidir Shortest Paths", "g3_shortest_us"),
            ("G4: PageRank (20 iters)", "g4_pagerank_us"),
            ("G6: 500 Adamic-Adar Top-10", "g6_similar_us"),
        ],
        ["behemoth", "sqlite3", "libmdbx"],
    )
    (CHARTS_DIR / "graph_algorithms.svg").write_text(
        gr.render_grouped_bar_svg(
            "Columnar CSR Graph Algorithms (50k Nodes, 500k Edges)",
            "Log10 scale (milliseconds, lower is better) — Behemoth CSR vs SQLite 3.54.1 C & libmdbx",
            algo_rows,
            [(n, c) for k, n, c in gr.ENGINE_META if k in ("behemoth", "sqlite3", "libmdbx")],
            log_scale=True,
        )
    )

    # SVG 2: Columnar PropertyGraph Aggregations (Job-Finder 20k jobs, 60k edges) — linear scale
    agg_rows = gr.collect_rows(
        results,
        [
            ("G8a: Columnar Skill Demand (AVG score)", "g8_agg_us"),
            ("G8b: 2-Hop Bipartite Projection", "g8_proj_us"),
        ],
        ["behemoth", "sqlite3"],
    )
    (CHARTS_DIR / "graph_aggregations.svg").write_text(
        gr.render_grouped_bar_svg(
            "Columnar Graph Aggregations & Bipartite Projection (Job-Finder Workload)",
            "Linear scale (milliseconds, lower is better) — 20k jobs, 200 companies, 64 skills, 60k edges",
            agg_rows,
            [(n, c) for k, n, c in gr.ENGINE_META if k in ("behemoth", "sqlite3")],
            log_scale=False,
        )
    )

    beh = results["behemoth"]
    sq = results["sqlite3"]
    mx = results.get("libmdbx", {})

    metrics = [
        ("G1: Build Graph (50k nodes, 500k edges)", "g1_build_us"),
        ("G2: 2,000 2-Hop Ego Subgraphs (w ≥ 0.6)", "g2_ego_us"),
        ("G3: 500 Bidirectional Shortest Paths", "g3_shortest_us"),
        ("G4: PageRank (20 iterations, 500k edges)", "g4_pagerank_us"),
        ("G5a: Weakly Connected Components (WCC)", "g5_wcc_us"),
        ("G5b: Label Propagation Communities (10 iters)", "g5_lpa_us"),
        ("G6: 500 Adamic-Adar Top-10 Similarity", "g6_similar_us"),
        ("G7: Exact Triangle Count (50k V, 500k E)", "g7_triangles_us"),
        ("G8a: Columnar Skill Demand (`AVG(score)`)", "g8_agg_us"),
        ("G8b: 2-Hop Bipartite Projection (`Company × Skill`)", "g8_proj_us"),
    ]

    lines = [
        "| Graph Benchmark | Behemoth CSR (Z) | SQLite 3.54.1 (C) | libmdbx (C) | Speedup vs SQLite | Speedup vs libmdbx |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for label, key in metrics:
        bv = beh.get(key)
        sv = sq.get(key)
        mv = mx.get(key)
        sp_sq = f"**{sv / bv:.1f}×**" if (bv and sv) else "—"
        sp_mx = f"**{mv / bv:.1f}×**" if (bv and mv) else "—"
        lines.append(f"| {label} | **{gr.fmt_ms(bv)}** | {gr.fmt_ms(sv)} | {gr.fmt_ms(mv)} | {sp_sq} | {sp_mx} |")

    cpu = gr.get_cpu_model()
    now_str = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    md = f"""# Behemoth Columnar CSR Property Graph Benchmarks

> **Date:** {now_str} · **Host CPU:** {cpu} · **Graph Scale:** 50,000 nodes / 500,000 directed weighted edges + 20k-job bipartite PropertyGraph

Behemoth's **Columnar CSR Property Graph** (`src/graph/`) pairs **Behemoth Columnar `Table(.column)`** property storage with contiguous **bidirectional Compressed Sparse Row (CSR)** adjacency arrays (`CsrRel`), delivering cache-local O(1) neighbor slice lookups, linear sorted merge-intersections, and content-addressed snapshot persistence (`BHG1` / `BHPG`) — with zero Cypher/SQL interpreter overhead.

## Visual Comparison

### 1. Core Graph Algorithms (50k Nodes, 500k Edges)

![Graph Algorithms Comparison](charts/graph_algorithms.svg)

### 2. Columnar Graph Aggregations & Bipartite Projection (`job_finder` Workload)

![Graph Aggregations Comparison](charts/graph_aggregations.svg)

## Complete Results Table

{chr(10).join(lines)}

- **Exact Triangles Counted (G7):** `{beh['triangles']}` in `{gr.fmt_ms(beh['g7_triangles_us'])}`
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
"""
    (BENCH_DIR / "GRAPH_BENCHMARKS.md").write_text(md)
    print("\n" + "\n".join(lines))
    print(f"\nGenerated English Graph Benchmark report & SVGs in {BENCH_DIR}")


if __name__ == "__main__":
    main()
