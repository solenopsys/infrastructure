#!/usr/bin/env python3
"""Serve HTTP from a running Detonation cluster, one port per node."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import threading
import time
import urllib.parse

from blocks import ROOT, read_blob, read_pdf, rpc


class DetonationNodeClient:
    def __init__(self, node_num, profile):
        self.node_num = node_num
        self.profile = profile
        self.lock = threading.Lock()

    def call(self, service, method, *args):
        with self.lock:
            return rpc(self.profile, [(service, method, args)])[0]

    def fetch_pdf(self, sha):
        if len(sha) != 64 or len(bytes.fromhex(sha)) != 32:
            raise ValueError("Invalid PDF digest")
        row = self.call("datasheets", "manifest", sha)
        with self.lock:
            return read_pdf(self.profile, sha, row["value"])

    def get_spa_asset(self, path: str) -> tuple[str, bytes] | None:
        key_map = {"/": "index", "/index.html": "index", "/styles.css": "styles", "/main.js": "main", "/converged-core.wasm": "wasm"}
        key = key_map.get(path)
        if not key:
            return None
        spa = self.call("config", "get", "/apps/datasheets/spa")
        entry = spa.get(key)
        if not entry:
            return None
        with self.lock:
            return entry["mime"], read_blob(self.profile, entry)


def make_handler(client: DetonationNodeClient):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def send_json(self, code: int, obj):
            body = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path
            qs = urllib.parse.parse_qs(parsed.query)

            try:
                if path == "/api/cluster":
                    snap = client.call("cluster", "snapshot")
                    self.send_json(200, {
                        "node": client.node_num,
                        "nodes_online": snap.get("totals", {}).get("fresh_nodes", 3),
                        "total_parts": 0,
                    })
                    return

                if path == "/api/search":
                    q = qs.get("q", [""])[0]
                    mode = qs.get("mode", ["prefix"])[0]
                    limit = int(qs.get("limit", ["30"])[0])
                    offset = int(qs.get("offset", ["0"])[0])
                    res = client.call("datasheets", "search", q, limit, offset, mode)
                    self.send_json(200, res)
                    return

                if path.startswith("/api/datasheet/") and path.endswith(".pdf"):
                    sha = path[len("/api/datasheet/"):-4].lower()
                    pdf = client.fetch_pdf(sha)
                    self.send_response(200)
                    self.send_header("Content-Type", "application/pdf")
                    self.send_header("Content-Disposition", f'inline; filename="{sha}.pdf"')
                    self.send_header("Content-Length", str(len(pdf)))
                    self.end_headers()
                    self.wfile.write(pdf)
                    return

                asset = client.get_spa_asset(path)
                if asset:
                    mime, body = asset
                    self.send_response(200)
                    self.send_header("Content-Type", mime)
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return

                self.send_json(404, {"error": "not_found"})
            except Exception as exc:
                self.send_json(500, {"error": str(exc)})

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--state-dir", type=Path, default=ROOT / "rd/datasheets-tools/cluster-state")
    parser.add_argument("--disk-mib", type=int, default=16384, help="Disk size per VM in MiB (default 16384 = 16 GiB)")
    parser.add_argument("--base-http-port", type=int, default=8081, help="HTTP ports for Node 1, 2, 3 (8081, 8082, 8083)")
    parser.add_argument("--host", default=os.environ.get("DATASHEETS_HOST", "127.0.0.1"), help="HTTP bind address")
    args = parser.parse_args()

    args.state_dir.mkdir(parents=True, exist_ok=True)
    print(f"[cluster] Starting 3-node Detonation cluster ({args.disk_mib} MiB = {args.disk_mib // 1024} GiB disk/node)...", flush=True)
    print(f"[cluster] State directory: {args.state_dir}", flush=True)
    print(f"[cluster] Run: DETONATION_QEMU_DISK_MIB={args.disk_mib} zig build qemu-management -Dvsr-kv=true -Dmanagement-dir={args.state_dir}", flush=True)

    profile_path = args.state_dir / "management.json"
    if not profile_path.exists():
        print(f"[cluster] Waiting for {profile_path} (start the 3-VM cluster first)...", flush=True)
        while not profile_path.exists():
            time.sleep(0.5)

    profile = json.loads(profile_path.read_text())
    node_profiles = profile.get("nodes") or [{"node": 1, **profile}]
    servers = []
    for idx, np in enumerate(node_profiles):
        port = args.base_http_port + idx
        client = DetonationNodeClient(np["node"], np)
        srv = ThreadingHTTPServer((args.host, port), make_handler(client))
        t = threading.Thread(target=srv.serve_forever, daemon=True)
        t.start()
        servers.append((srv, t))
        print(f"[cluster] Node #{np['node']} Datasheets SPA & API live on http://{args.host}:{port}", flush=True)

    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        for srv, _ in servers:
            srv.shutdown()


if __name__ == "__main__":
    main()
