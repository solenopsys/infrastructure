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

from qemu_persistent_test import cluster
from deploy_service import call, deploy, prepare_client

root = Path(__file__).resolve().parents[3]
image = root / "platform/detonation/zig-out/detonation-kv.img"
fixtures = root / "rutines/wt/src/tls/test_certs.zig"


def main():
    with tempfile.TemporaryDirectory(prefix="organic-qemu-") as state:
        directory = Path(state)
        prepare_client(directory)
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
            service_dir = root / "platform/detonation/services"
            call(directory, first, "orders", "get", {"id":"a"}, error="unknown_method")
            deploy(directory, first, "orders", service_dir / "orders.ts", 3)
            deploy(directory, first, "notes", service_dir / "notes.ts", 3)
            assert call(directory, first, "notes", "ping") == {"message":"ready"}
            assert call(directory, first, "notes", "save", {"id":"o-42", "text":"hello"}) == {"text":"hello"}
            assert call(directory, first, "notes", "save", {"id":"a-1", "text":"two"}) == {"text":"two"}
            assert call(directory, first, "notes", "pair", {"id":"o-42"}, "a-1") == {"texts":["hello","two"]}
            order = dict(id="o-42", operationId="op-71", status="new")
            def orders(method, value, **kwargs):
                return call(directory, first, "orders", method, value, **kwargs)
            orders("create", order, denied=True)
            orders("get", {"id": "o-42"}, error="not_found")
            orders("create", dict(order, status="bad"), error="invalid_arguments")
            orders("get", {"id":"a", "tag":"private"}, error="invalid_arguments")
            orders("list", {"limit":11}, error="invalid_arguments")
            orders("unsupported", {}, error="unknown_method")
            created = orders("create", order)
            assert created["id"] == "o-42" and int(created["updated_at"]) > 0
            assert orders("create", order) == created
            orders("create", dict(order, id="a-1"), error="conflict")
            orders("create", dict(order, operationId="different"), error="conflict")
            assert orders("get", {"id":"o-42"}) == {"order": dict(created, status="new")}
            other = orders("create", dict(order, id="a-1", operationId="op-72"))
            before_restart = orders("list", {})
            assert before_restart == {
                "total": 2, "items": [dict(other, status="new"), dict(created, status="new")]}
            assert orders("list", {"offset": 0, "limit": 1, "status": "new"}) == {
                "total": 2, "items": [dict(other, status="new")]}
            assert orders("list", {"offset": 1, "limit": 1}) == {
                "total": 2, "items": [dict(created, status="new")]}
            assert call(directory, first, "notes", "read", {"id":"o-42"}) == {"text":"hello"}
            updated = directory / "updated.ts"
            updated.write_text((service_dir / "notes.ts").read_text().replace('"ready"', '"updated"'))
            deploy(directory, first, "notes", updated, 3)
            assert call(directory, first, "notes", "ping") == {"message":"updated"}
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
            # Check the entire persisted set before issuing any write or replay.
            assert call(directory, second, "orders", "list", {}) == before_restart
            for item in before_restart["items"]:
                assert call(directory, second, "orders", "get", {"id": item["id"]}) == {"order": item}
            assert call(directory, second, "orders", "create", order) == created
            assert call(directory, second, "notes", "ping") == {"message":"updated"}
            assert call(directory, second, "notes", "read", {"id":"o-42"}) == {"text":"hello"}
            assert call(directory, second, "orders", "list", {}) == before_restart
            print("ORDERS RESTART PASS", before_restart, flush=True)
            restored = call(directory, second, "mosaic", "get", digest)
            assert restored["hash"] == digest and base64.b64decode(restored["data"]) == block
            print("ORGANIC RESTART PASS", digest, flush=True)


if __name__ == "__main__":
    main()
