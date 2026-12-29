#!/usr/bin/env python3
"""Head-to-head SmartWorkshop benchmark runner:
Behemoth (ReleaseFast) vs SQLite 3.54.1 C vs SQL-Monster (Columnar+Vector) vs libmdbx.
"""
import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
BEHEMOTH_DIR = HERE.parents[2]
INFRA_DIR = BEHEMOTH_DIR.parents[1]
RD_DIR = Path("/home/alexstorm/distrib/business/rd")
OUT_DIR = Path("/tmp/behemoth-compare-bin")
OUT_DIR.mkdir(parents=True, exist_ok=True)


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


def fmt_ms(us):
    if us is None:
        return "—"
    return f"{us / 1000.0:.2f} ms"


def main():
    results = {}

    # 1. Behemoth (ReleaseFast)
    print("-> Running Behemoth (ReleaseFast)...")
    behemoth_bin = BEHEMOTH_DIR / "zig-out/z/bench-smartworkshop"
    if not behemoth_bin.exists():
        run_cmd([str(INFRA_DIR / "lang/Z/z"), "build", ".", "bench-smartworkshop"], cwd=BEHEMOTH_DIR)
    out = run_cmd([str(behemoth_bin)])
    results["behemoth"] = extract_json(out)

    # 2. SQLite 3.54.1 C
    print("-> Compiling & running SQLite 3.54.1 C (-O3)...")
    sqlite_bin = OUT_DIR / "sqlite_bench"
    run_cmd(["gcc", "-O3", str(HERE / "sqlite_bench.c"), "-lsqlite3", "-lm", "-o", str(sqlite_bin)])
    results["sqlite3"] = extract_json(run_cmd([str(sqlite_bin)]))

    # 3. SQL-Monster Columnar (stanchion) + Vector (vec0)
    monster_lib = RD_DIR / "sql-monster/zig-out/lib/libsqlite3.a"
    monster_inc = RD_DIR / "sql-monster"
    if monster_lib.exists():
        print("-> Compiling & running SQL-Monster Columnar + Vector (-O3)...")
        monster_bin = OUT_DIR / "sqlmonster_bench"
        run_cmd([
            "gcc", "-O3", "-no-pie",
            f"-I{monster_inc}",
            f"-I{monster_inc}/vendor",
            str(HERE / "sqlmonster_bench.c"),
            str(monster_lib),
            "-lpthread", "-ldl", "-lm",
            "-o", str(monster_bin),
        ])
        results["sql_monster"] = extract_json(run_cmd([str(monster_bin)]))
    else:
        print("!! Skipping SQL-Monster (libsqlite3.a not found)")

    # 4. libmdbx C
    mdbx_obj = RD_DIR / "libmdbx/mdbx-static.o"
    mdbx_inc = RD_DIR / "libmdbx"
    if mdbx_obj.exists():
        print("-> Compiling & running libmdbx (-O3)...")
        mdbx_bin = OUT_DIR / "mdbx_bench"
        run_cmd([
            "gcc", "-O3", "-no-pie",
            f"-I{mdbx_inc}",
            str(HERE / "mdbx_bench.c"),
            str(mdbx_obj),
            "-lpthread", "-lm",
            "-o", str(mdbx_bin),
        ])
        results["libmdbx"] = extract_json(run_cmd([str(mdbx_bin)]))
    else:
        print("!! Skipping libmdbx (mdbx-static.o not found)")

    metrics = [
        ("B1: 50k Relational Load", "b1_load_us"),
        ("B1: 5k Point Lookups", "b1_lookup_us"),
        ("B1: 200 Indexed Range Scans", "b1_range_us"),
        ("B2: 20k Tree Load", "b2_load_us"),
        ("B2: 500 Ancestor Climbs", "b2_ancestors_us"),
        ("B2: 50 Subtree BFS", "b2_subtree_us"),
        ("B3: 50k Schedule Slots Load", "b3_load_us"),
        ("B3: 1k Booking Conflict Checks", "b3_conflict_us"),
        ("B3: 100 Free-Gap Sweep-Lines", "b3_gaps_us"),
        ("B4: 100k Telemetry Load", "b4_col_load_us"),
        ("B4: 100k Group Aggregation", "b4_col_agg_us"),
        ("B4: Sliding Time Windows", "b4_win_us"),
        ("B4: Latest-Per-Key (50 devs)", "b4_latest_us"),
        ("B5: 10k FTS Index Build", "b5_index_us"),
        ("B5: 200 FTS BM25 AND Queries", "b5_search_us"),
        ("B6: 5k x 64d Vector Build", "b6_build_us"),
        ("B6: 100 Top-10 Vector Search", "b6_search_us"),
    ]

    print("\n| Benchmark | Behemoth (Z) | SQLite 3.54 C | SQL-Monster (Col/Vec) | libmdbx (C) |")
    print("|---|---:|---:|---:|---:|")
    for label, key in metrics:
        b = fmt_ms(results.get("behemoth", {}).get(key))
        s = fmt_ms(results.get("sqlite3", {}).get(key))
        m = fmt_ms(results.get("sql_monster", {}).get(key))
        x = fmt_ms(results.get("libmdbx", {}).get(key))
        print(f"| {label} | {b} | {s} | {m} | {x} |")

    beh = results["behemoth"]
    print(f"\nBehemoth HNSW Recall@10: {beh['b6_recall_pct']:.1f}%")
    print(f"Behemoth Snapshot GC (200 CoW tx): {beh['b7_gc_us'] / 1000.0:.2f} ms, freed {beh['b7_freed_blocks']} blocks ({beh['b7_reclaimed_pct']:.1f}%)")

    report_path = OUT_DIR / "comparison_report.json"
    report_path.write_text(json.dumps(results, indent=2))
    print(f"Saved JSON report to {report_path}")

    # Automatically regenerate English Markdown report & SVG charts inside platform/behemoth/benchmarks/
    run_cmd([sys.executable, str(HERE / "generate_report.py"), "--input", str(report_path)])


if __name__ == "__main__":
    main()
