#!/usr/bin/env python3
"""Publish Datasheets assets, PDF metadata and search index over NRPC."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import zipfile

from blocks import ROOT, put, rpc, store_blob, store_pdf

DEMO_DIR = ROOT / "demos/datasheets"
RD = ROOT / "rd/datasheets-tools"
ZRUN_COMPILE = ROOT / "libs/zRun/zig-out/bin/zrun-compile"
BUN = shutil.which("bun") or Path.home() / ".bun/bin/bun"


def deploy_zrun_service(work_dir: Path, profile: dict):
    ts_src = DEMO_DIR / "service/datasheets.ts"
    js_out = work_dir / "datasheets.js"
    subprocess.run([BUN, "build", str(ts_src), "--target", "browser", "--outfile", str(js_out)], check=True)
    code = subprocess.check_output([ZRUN_COMPILE, str(js_out)])
    if not code.startswith(b"ZRUNBC01") or len(code) > 4096:
        raise ValueError(f"Invalid zRun bytecode size: {len(code)}")
    block = code.ljust(4096, b"\x00")
    digest, = put(profile, [block], min(3, len(profile.get("nodes") or [profile])), {})
    rpc(profile, [("config", "set", ["/services/datasheets", {"hash": digest, "length": len(code)}])])
    print(f"[import] Deployed zRun TypeScript service 'datasheets' ({len(code)} B, hash={digest[:12]}...)", flush=True)


def upload_static_spa(profile: dict, node_counts: dict[int, int]):
    dist = DEMO_DIR / "web/dist"
    assets = {}
    for key, fname, mime in [
        ("index", "index.html", "text/html; charset=utf-8"),
        ("styles", "styles.css", "text/css; charset=utf-8"),
        ("main", "main.js", "application/javascript; charset=utf-8"),
    ]:
        raw = (dist / fname).read_bytes()
        node_count = len(profile.get("nodes") or [profile])
        assets[key] = dict(mime=mime, **store_blob(profile, raw, min(2, node_count), node_counts))
    rpc(profile, [("config", "set", ["/apps/datasheets/spa", assets])])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", type=Path, required=True, help="JSON profile for ingress node 1")
    parser.add_argument("--catalog", type=Path, default=RD / "out/catalog.ndjson")
    parser.add_argument("--max-pdfs", type=int, default=20, help="Number of datasheets to ingest (0 = all)")
    parser.add_argument("--replicas", type=int, default=1, help="Mosaic replica count for datasheets (1 = max 48 GiB capacity)")
    parser.add_argument("--archive", type=Path, default=ROOT.parent / "datasheets.zip")
    args = parser.parse_args()

    profile = json.loads(args.profile.read_text())
    node_counts: dict[int, int] = {0: 0, 1: 0, 2: 0}

    with tempfile.TemporaryDirectory(prefix="datasheets-") as td:
        work_dir = Path(td)


        t0 = time.monotonic()
        deploy_zrun_service(work_dir, profile)
        upload_static_spa(profile, node_counts)

        ingested_pdfs: set[str] = set()
        ingested_parts = 0
        pending_db_calls: list[tuple[str, str, list]] = []

        def flush_db_calls():
            if not pending_db_calls:
                return
            for i in range(0, len(pending_db_calls), 16):
                replies = rpc(profile, pending_db_calls[i:i + 16])
                for rep in replies:
                    if "error" in rep:
                        raise RuntimeError(f"datasheets batch error: {rep}")
            pending_db_calls.clear()

        with zipfile.ZipFile(args.archive, "r") as zf, args.catalog.open("r", encoding="utf-8") as cf:
            for line in cf:
                rec = json.loads(line)
                sha = rec["pdf_sha256"]
                if sha not in ingested_pdfs:
                    if args.max_pdfs and len(ingested_pdfs) >= args.max_pdfs:
                        continue
                    pdf_bytes = zf.read(rec["pdf_zip_member"])
                    reference = store_pdf(profile, pdf_bytes, rec, args.replicas, node_counts)
                    pending_db_calls.append(("datasheets", "putManifest", [sha, reference]))
                    ingested_pdfs.add(sha)
                    print(f"[import] PDF {len(ingested_pdfs)} {rec['mpn']} meta={reference['meta']}", flush=True)

                pending_db_calls.append(("datasheets", "put", [{
                    "mpn": rec["mpn"],
                    "manufacturer": rec["manufacturer"],
                    "category": rec["category"],
                    "description": rec["description"],
                    "pdf_sha256": sha,
                    "pdf_size": rec["pdf_size"],
                    "has_pdf": True,
                }]))
                ingested_parts += 1
                if len(pending_db_calls) >= 16:
                    flush_db_calls()
                if args.max_pdfs and ingested_parts >= args.max_pdfs * 5:
                    break
            flush_db_calls()

        elapsed = time.monotonic() - t0
        print(
            f"[import] COMPLETE in {elapsed:.2f}s: {ingested_parts} parts, {len(ingested_pdfs)} PDFs | "
            f"Mosaic cluster distribution by node = {node_counts}",
            flush=True,
        )


if __name__ == "__main__":
    main()
