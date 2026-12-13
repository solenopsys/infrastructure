"""Exercise the actual Organic CLI and zRun NRPC plugin on disposable QEMU disks."""
import base64
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

from qemu_persistent_test import cluster

root = Path(__file__).resolve().parents[3]
organic = root / "tools/organic/zig-out/bin/organic"
compiler = root / "libs/zRun/zig-out/bin/zrun-compile"
image = root / "platform/detonation/zig-out/detonation-kv.img"
fixtures = root / "rutines/wt/src/tls/test_certs.zig"


def call(directory, profile, service, method, *args, denied=False):
    path = directory / "request.json"
    path.write_text(json.dumps(dict(service=service, method=method, args=args,
                                    auth="bad" if denied else profile["auth"])))
    env = dict(os.environ, ORGANIC_BUILD_DIR=str(directory), NRPC_ADDRESS=profile["address"],
               NRPC_PORT=str(profile["port"]), NRPC_CA_FILE=profile["ca_file"], NRPC_TIMEOUT_MS="12000")
    deadline = time.monotonic() + 50
    while True:
        result = subprocess.run([organic, "detonation", "call", "@" + str(path)],
                                env=env, capture_output=True, text=True, timeout=18)
        if denied and "code=unauthorized" in result.stderr:
            print("Organic denied", method, flush=True)
            return
        if result.returncode == 0 and result.stdout.strip():
            assert not denied, "Unauthorized request accepted"
            reply = json.loads(result.stdout)
            if service != "cluster" or reply["totals"]["fresh_nodes"] == 3:
                print("Organic", service, method, "PASS", flush=True)
                return reply
        if time.monotonic() >= deadline or (result.returncode and "CONNECTION_CLOSE" not in result.stderr and "timeout" not in result.stderr.lower()):
            raise RuntimeError(f"{service}.{method}: {result.stderr[-850:]}")
        time.sleep(1)


def main():
    with tempfile.TemporaryDirectory(prefix="organic-qemu-") as state:
        directory = Path(state)
        source = directory / "call.js"
        source.write_text('var req = JSON.parse(JSON.parse(__host("")).cli.param);\n'
                          'print(__host(JSON.stringify({op:"plugin.call",plugin:"nrpc",method:"call",payload:req})));\n')
        (directory / "organic.json").write_text('{"artifacts":{"test/detonation":{}}}')
        artifacts = directory / "artifacts/test"
        artifacts.mkdir(parents=True)
        with (artifacts / "detonation.zbc").open("wb") as output:
            subprocess.run([compiler, source], stdout=output, check=True)
        command = [sys.executable, Path(__file__).with_name("qemu_kv_cluster.py"),
                   image, "--serve", state, fixtures]
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
            reservation.bind(("127.0.0.2", 0))
            port = reservation.getsockname()[1]
        block = os.urandom(4096)
        digest = hashlib.sha256(block).hexdigest()
        encoded = base64.b64encode(block).decode()
        with cluster(command, directory, 256, port) as first:
            call(directory, first, "cluster", "snapshot")
            call(directory, first, "mosaic", "put", encoded, "2", denied=True)
            put = call(directory, first, "mosaic", "put", encoded, "2")
            assert put["hash"] == digest and len(set(put["nodes"])) == 2
            stat = call(directory, first, "mosaic", "stat", digest)
            assert stat["reachable_replicas"] == 2 and not stat["degraded"]
            call(directory, first, "mosaic", "get", digest, denied=True)
            assert call(directory, first, "mosaic", "get", digest)["data"] == encoded
        with cluster(command, directory, 512, port) as second:
            assert first["auth"] == second["auth"]
            call(directory, second, "cluster", "snapshot")
            restored = call(directory, second, "mosaic", "get", digest)
            assert restored["hash"] == digest and base64.b64decode(restored["data"]) == block
            print("ORGANIC RESTART PASS", digest, flush=True)


if __name__ == "__main__":
    main()
