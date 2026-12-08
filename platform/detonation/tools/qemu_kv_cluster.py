#!/usr/bin/env python3
"""Run VSR and Behemoth on three Revolution guests and stop the first primary."""

import base64
import hashlib
import json
import fcntl
import os
from pathlib import Path
import queue
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request


def verify(template, directory, ptah=False, management=None, serve=False, mosaic=False, config_test=False, standalone=False, hw_test=False, http_port=None, expected_page=None, persistent=False):
    if http_port is None:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
            reservation.bind(("", 0))
            port = reservation.getsockname()[1]
        network = f"socket,id=net0,mcast=239.44.0.2:{port},localaddr=127.0.0.1"
    else:
        network = f"user,id=net0,hostfwd=tcp:127.0.0.1:{http_port}-:80"

    node_count = 1 if standalone else 3
    tokens = {}
    guests = {}
    readers = []
    lines = []
    output = queue.Queue()

    def read(index, generation, process):
        for line in process.stdout:
            output.put((index, generation, line.rstrip()))
        output.put((index, generation, None))

    def start(index, generation):
        config = directory / f"node-{index}.bin"
        disk = directory / f"node-{index}.raw"
        if generation == 0 and (not (serve or persistent) or not disk.exists()):
            shutil.copyfile(template, disk)
        seed = os.urandom(32)
        mode = b"NODEHTTP" if http_port is not None else b"NODE0001" if standalone else b"MGMT0001" if serve or mosaic or config_test else b"MGMTEST1" if management else b"PTAH0001" if ptah else b"QMSH0001"
        config.write_bytes(mode + seed + time.time_ns().to_bytes(8, "little"))
        tokens[index] = hashlib.sha256(b"detonation-gates/v1" + seed).hexdigest()
        subprocess.run(["mcopy", "-o", "-i", disk, config, "::/NODECFG.BIN"], check=True)
        command = [
            "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu", "cortex-a53",
            "-smp", "4", "-m", "256M", "-nographic", "-monitor", "none",
            "-bios", "/usr/share/AAVMF/AAVMF_CODE.fd",
            "-global", "virtio-mmio.force-legacy=off",
            "-netdev", network,
            "-device", f"virtio-net-device,netdev=net0,mac=52:54:00:44:54:{index + 1:02x}",
            "-drive", f"file={disk},format=raw,if=none,id=disk0,cache=writeback",
            "-device", "virtio-blk-device,drive=disk0,bootindex=1",
        ]
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        guests[index] = (generation, process)
        thread = threading.Thread(target=read, args=(index, generation, process))
        thread.start()
        readers.append(thread)

    def wait_for(predicate, description):
        deadline = time.monotonic() + 55
        while True:
            if result := predicate():
                return result
            try:
                index, generation, line = output.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                raise RuntimeError(f"timed out waiting for {description}") from None
            if line is None:
                if index in guests and guests[index][0] == generation:
                    raise RuntimeError(f"guest {index} exited while waiting for {description}")
                continue
            lines.append((index, generation, line))
            print(f"node {index}.{generation} {line}", flush=True)
            if "[microcore] panic:" in line:
                raise RuntimeError(f"guest {index} panicked")

    def applied(nodes, value, generation=0, operation=None):
        return all(any(i == index and g == generation and f"KV APPLIED index={index} value={value}" in line
                       and (operation is None or line.endswith(f"op={operation}"))
                       for i, g, line in lines) for index in nodes)

    def committed(value):
        for _, _, line in lines:
            if match := re.search(rf"KV CLIENT COMMIT value={value} op=(\d+) primary=(\d+)", line):
                return tuple(map(int, match.groups()))
        return None

    try:
        for index in range(node_count):
            start(index, 0)
        if http_port is not None:
            url = f"http://127.0.0.1:{http_port}/hw"

            def http_ready(generation):
                return any(index == 0 and boot == generation and "HW HTTP READY" in line
                           for index, boot, line in lines)

            def page():
                with urllib.request.urlopen(url, timeout=10) as response:
                    assert response.status == 200 and response.headers.get_content_type() == "text/html"
                    return response.read()

            wait_for(lambda: http_ready(0), "guest HTTP listener")
            html = page()
            if expected_page is not None:
                assert html == expected_page.read_bytes()
                with urllib.request.urlopen(url, timeout=10) as response:
                    assert response.read() == html
                try:
                    urllib.request.urlopen(url + "/missing", timeout=10).close()
                except urllib.error.HTTPError as error:
                    assert error.code == 404
                    error.close()
                else:
                    raise AssertionError("unknown path must return 404")
                _, process = guests.pop(0)
                process.kill()
                process.wait(timeout=5)
                start(0, 1)
                wait_for(lambda: http_ready(1), "guest HTTP listener after reboot")
                assert page() == html
                print("QEMU HW HTTP PASS: direct guest HTTP, exact Buddy HTML and disk reboot", flush=True)
                return

            print(f"Detonation guest serving {url}", flush=True)
            while True:
                _, _, line = output.get()
                if line is None:
                    raise RuntimeError("HTTP guest exited")
                print(line, flush=True)
        if serve or management:
            from qemu_wt_forward import Forward
            client, fixtures = management if management else (None, serve)
            ca = directory / "test-ca.pem"
            pem = fixtures.read_text().split("pub const test_localhost_pem =", 1)[1].split(";", 1)[0]
            ca.write_text("\n".join(line.strip()[2:] for line in pem.splitlines() if line.strip()) + "\n")
        if serve:
            wait_for(lambda: all(any(i == node and "KV REPLICA READY" in line for i, _, line in lines)
                                 for node in range(node_count)), "management nodes")
            with Forward(port) as proxy:
                profile = directory / "management.json"
                fd = os.open(profile, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
                try:
                    os.fchmod(fd, 0o600)
                    with os.fdopen(fd, "w", closefd=False) as output_file:
                        json.dump({"address": "127.0.0.1", "port": proxy.port,
                                   "alpn": "solenopsys-rpc/1", "server_name": "localhost",
                                   "ca_file": str(ca.resolve()), "auth": tokens[0]}, output_file)
                finally:
                    os.close(fd)
                print(f"WT management endpoint on 127.0.0.1:{proxy.port}, profile {profile}", flush=True)
                try:
                    while True:
                        i, _, line = output.get()
                        if line is None:
                            print(f"node {i} exited", flush=True)
                            if i == 0:
                                raise RuntimeError("management gateway exited")
                except KeyboardInterrupt:
                    return
        if hw_test:
            def ready(generation):
                return any(index == 0 and boot == generation and "KV REPLICA READY" in line
                           for index, boot, line in lines)

            wait_for(lambda: ready(0), "single Detonation node")
            with Forward(port) as proxy:
                def call(service, method, *args):
                    for _ in range(8):
                        result = subprocess.run(
                            [client, str(proxy.port), ca, service, method, json.dumps(args)],
                            capture_output=True, text=True, timeout=16,
                            env={**os.environ, "DETONATION_TEST_TOKEN": tokens[0]},
                        )
                        if result.returncode == 0:
                            response = json.loads(result.stdout)
                            if response != {"error": "unavailable"}:
                                return response
                        time.sleep(0.4)
                    raise RuntimeError(f"{service}.{method} unavailable: {result.stderr}")

                page = call("hw", "get")
                block = base64.b64decode(page["data"], validate=True)
                assert len(block) == 4096 and hashlib.sha256(block).hexdigest() == page["hash"]
                assert page["content_type"].startswith("text/html")
                assert b"<title>HW</title>" in block[:page["length"]]
                assert b"Hello from Detonation!" in block[:page["length"]]
                assert not any(block[page["length"]:])

                assert call("config", "set", "/hw/verified", True)["revision"] > 0
                snapshot = call("cluster", "snapshot")
                assert len(snapshot["nodes"]) == 1 and snapshot["totals"]["fresh_nodes"] == 1
                assert snapshot["totals"]["running_sets"] >= 4

                _, process = guests.pop(0)
                process.kill()
                process.wait(timeout=5)
                start(0, 1)
                wait_for(lambda: ready(1), "single Detonation node restarted")
                assert call("hw", "get") == page
                assert call("config", "get", "/hw") == {"verified": True}
                print("QEMU HW PASS: one Detonation node, verified HTML block and persisted VSR config", flush=True)
            return
        if config_test:
            def ready(generation):
                return all(any(index == node and boot == generation and "KV REPLICA READY" in line
                               for index, boot, line in lines) for node in range(3))

            wait_for(lambda: ready(0), "three settings nodes")
            with Forward(port) as proxy:
                def call(method, *args, auth=None):
                    for _ in range(8):
                        result = subprocess.run(
                            [client, str(proxy.port), ca, "config", method, json.dumps(args)],
                            capture_output=True, text=True, timeout=16,
                            env={**os.environ, "DETONATION_TEST_TOKEN": tokens[0] if auth is None else auth},
                        )
                        if result.returncode == 0:
                            response = json.loads(result.stdout)
                            if response != {"error": "unavailable"}:
                                return response
                        time.sleep(0.4)
                    raise RuntimeError(f"Config {method} unavailable: {result.stderr}")

                assert call("set", "/services/api/port", 1, auth="bad") == {"error": "unauthorized"}
                assert call("get", "") == {}
                assert call("set", "broken/path", 1) == {"error": "invalid_arguments"}
                assert call("set", "/services/api", {"port": 443, "hosts": ["old", "edge"]})["revision"] > 0
                assert call("set", "/services/api/port", 8443)["revision"] > 0
                assert call("set", "/services/api/hosts/0", "gateway")["revision"] > 0
                assert call("set", "/services/ui/a~1b~0", None)["revision"] > 0
                assert call("set", "/services/api/port/extra", True) == {"error": "update_rejected"}
                expected = {"services": {"api": {"port": 8443, "hosts": ["gateway", "edge"]}, "ui": {"a/b~": None}}}
                assert call("get", "/services/api/port") == 8443
                assert call("get", "/services") == expected["services"]
                assert call("get", "/services/ui/a~1b~0") is None
                assert call("get", "/missing") == {"error": "not_found"}
                assert call("get", "") == expected

                for index in range(3):
                    _, process = guests.pop(index)
                    process.kill()
                    process.wait(timeout=5)
                for index in range(3):
                    start(index, 1)
                wait_for(lambda: ready(1), "three settings nodes restarted on their original disks")
                assert call("get", "") == expected
                assert call("set", "/services/api/port", 9443)["revision"] > 0
                assert call("get", "/services/api") == {"port": 9443, "hosts": ["gateway", "edge"]}
                print("QEMU CONFIG PASS: WT path writes, subtree reads and full cluster disk restart", flush=True)
            return
        if mosaic:
            def stop(index):
                _, process = guests.pop(index)
                process.kill()
                process.wait(timeout=5)

            with Forward(port) as proxy:
                def call(method, *args):
                    for _ in range(8):
                        result = subprocess.run(
                            [client, str(proxy.port), ca, "mosaic", method, json.dumps(args)],
                            capture_output=True, text=True, timeout=16,
                            env={**os.environ, "DETONATION_TEST_TOKEN": tokens[0]},
                        )
                        if result.returncode == 0:
                            return json.loads(result.stdout)
                        time.sleep(0.4)
                    raise RuntimeError(f"Mosaic {method}: {result.stderr}")

                wait_for(lambda: all(any(index == node and "KV REPLICA READY" in line
                                         for index, _, line in lines) for node in range(3)), "Mosaic nodes")
                for marker in range(256):
                    block = bytes([marker]) * 4096
                    digest = hashlib.sha256(block).digest()
                    if digest[0] % 3 == 1:
                        break
                block_hash = digest.hex()
                encoded = base64.b64encode(block).decode()
                assert call("get", block_hash) == {"error": "not_found"}
                assert call("put", encoded, "4") == {"error": "invalid_arguments"}
                result = call("put", encoded, "2")
                assert result["hash"] == block_hash and result["replicas"] == 2 and result["nodes"] == [1, 2], result
                assert call("put", encoded, "1") == {"error": "replica_conflict"}
                assert call("get", block_hash) == {"hash": block_hash, "data": encoded}
                stop(2)
                time.sleep(5)
                result = call("stat", block_hash)
                assert result["degraded"] and result["reachable_replicas"] == 1, result
                assert call("get", block_hash) == {"hash": block_hash, "data": encoded}
                start(2, 1)
                wait_for(lambda: any(index == 2 and generation == 1 and "KV REPLICA READY" in line
                                     for index, generation, line in lines), "Mosaic disk restart")
                deadline = time.monotonic() + 30
                while call("stat", block_hash)["degraded"]:
                    if time.monotonic() > deadline:
                        raise RuntimeError("Mosaic replica did not return")
                    time.sleep(1)
                stop(1)
                deadline = time.monotonic() + 30
                while True:
                    result = call("get", block_hash)
                    if result == {"hash": block_hash, "data": encoded}:
                        break
                    if result != {"error": "unavailable"} or time.monotonic() > deadline:
                        raise RuntimeError(f"Mosaic read from the restarted disk failed: {result}")
                deadline = time.monotonic() + 10
                while not call("stat", block_hash)["degraded"]:
                    if time.monotonic() > deadline:
                        raise RuntimeError("Mosaic did not detect the second disconnected replica")
                    time.sleep(1)
                result = call("repair", block_hash)
                assert result["nodes"] == [0, 2] and result["replicas"] == 2, result
                assert call("stat", block_hash)["nodes"] == [0, 2]
                print("QEMU MOSAIC PASS: WT put/get/stat/repair, VSR placement, failover and replica disk restart", flush=True)
            return
        if management:
            wait_for(lambda: any("PTAH DEPLOY COMMITTED node=2" in line for _, _, line in lines), "Ptah deploy")
            with Forward(port) as proxy:
                def snapshot(token):
                    for _ in range(8):
                        result = subprocess.run([client, str(proxy.port), ca], capture_output=True, text=True,
                                                timeout=12, env={**os.environ, "DETONATION_TEST_TOKEN": token})
                        if result.returncode == 0:
                            return json.loads(result.stdout)
                        time.sleep(0.4)
                    raise RuntimeError("NRPC snapshot unavailable: " + result.stderr)
                assert snapshot("bad") == {"error": "unauthorized"}
                for _ in range(4):
                    view = snapshot(tokens[0])
                    fresh = view["nodes"]
                    if all(node["freshness"] == "fresh" and node["sample_interval_ns"] for node in fresh):
                        if any(item["id"] == 40 and item["observed"] == "running" for item in fresh[2]["sets"]):
                            break
                    time.sleep(1)
                else:
                    raise RuntimeError(f"missing fresh inventory: {fresh}")
                assert len(fresh) == 3 and all(node["vcpus"] == 4 and node["kv_heap_bytes"] > 0 for node in fresh)
                assert view["totals"]["fresh_nodes"] == 3 and view["totals"]["vcpus"] == 12
                _, target = guests.pop(2)
                target.kill()
                target.wait(timeout=5)
                time.sleep(5)
                view = snapshot(tokens[0])
                stale = view["nodes"]
                assert stale[2]["freshness"] == "stale"
                assert [(item["id"], item["observed"]) for item in stale[2]["sets"]] == [(item["id"], item["observed"]) for item in fresh[2]["sets"]]
                assert stale[0]["freshness"] == stale[1]["freshness"] == "fresh"
                assert view["totals"]["fresh_nodes"] == 2 and view["totals"]["vcpus"] == 8
                print("QEMU MANAGEMENT PASS: authenticated NRPC, three nodes, inventory and stale report", flush=True)
            return
        if ptah:
            wait_for(lambda: any("PTAH DEPLOY COMMITTED node=2" in line for _, _, line in lines), "Ptah deploy")
            _, target = guests.pop(2)
            target.kill()
            target.wait(timeout=5)
            start(2, 1)
            wait_for(lambda: all(any(marker in line and ("running=" not in marker or (i == 2 and g == 1)) for i, g, line in lines) for marker in (
                "PTAH API PASS node=0", "PTAH API PASS node=1",
                "PTAH node=2 set=40 running=true", "PTAH node=2 set=40 running=false",
            )), "Ptah WT API and replicated lifecycle")
            print("QEMU PTAH PASS: three node APIs and replicated start/stop", flush=True)
            return
        first, primary = wait_for(lambda: committed("a") if applied(range(3), "a") else None, "first durable PUT")
        if primary == 0:
            raise RuntimeError("the acceptance client shares the first primary")
        _, stopped = guests.pop(primary)
        stopped.kill()
        stopped.wait(timeout=5)
        print(f"stopped primary {primary}", flush=True)

        survivors = [index for index in range(3) if index != primary]
        second, new_primary = wait_for(lambda: committed("b") if applied(survivors, "b") else None, "surviving quorum")
        if second <= first or new_primary == primary:
            raise RuntimeError("invalid failover commit")
        def read_committed():
            for _, _, line in lines:
                if match := re.search(r"KV CLIENT GET value=b op=(\d+)", line):
                    return int(match.group(1))
            return None

        read_op = wait_for(read_committed, "ordered GET")

        start(primary, 1)
        wait_for(lambda: applied([primary], "b", 1, read_op) and any(
            i == primary and g == 1 and "reopened=true" in line for i, g, line in lines
        ), "reopened primary caught up through GET")
        _, stopped = guests.pop(primary)
        stopped.kill()
        stopped.wait(timeout=5)
        start(primary, 2)
        wait_for(lambda: any(
            i == primary and g == 2 and f"reopened=true op={read_op}" in line
            for i, g, line in lines
        ) and applied([primary], "b", 2, read_op), "caught-up snapshot survives a second cold restart")
        print("QEMU VSR KV PASS: three guests, primary crash, quorum PUT/GET and disk restart", flush=True)
    finally:
        for _, process in guests.values():
            if process.poll() is None:
                process.kill()
        for _, process in guests.values():
            process.wait(timeout=5)
        for thread in readers:
            thread.join()


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[2] == "--http-test":
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            http_port = reservation.getsockname()[1]
        with tempfile.TemporaryDirectory(prefix="detonation-http-") as directory:
            verify(Path(sys.argv[1]), Path(directory), standalone=True, http_port=http_port, expected_page=Path(sys.argv[3]))
        raise SystemExit(0)
    if len(sys.argv) == 5 and sys.argv[2] == "--serve-http":
        directory = Path(sys.argv[3]).resolve()
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        http_port = int(sys.argv[4])
        if not 1 <= http_port <= 65535:
            raise SystemExit("invalid HTTP port")
        with (directory / "management.lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise SystemExit(f"node directory is already in use: {directory}") from None
            try:
                verify(Path(sys.argv[1]), directory, standalone=True, http_port=http_port, persistent=True)
            except KeyboardInterrupt:
                pass
        raise SystemExit(0)
    ptah = len(sys.argv) == 3 and sys.argv[2] == "--ptah"
    mosaic = len(sys.argv) == 5 and sys.argv[2] == "--mosaic"
    config_test = len(sys.argv) == 5 and sys.argv[2] == "--config"
    hw_test = len(sys.argv) == 5 and sys.argv[2] == "--hw"
    management = tuple(map(Path, sys.argv[3:])) if len(sys.argv) == 5 and sys.argv[2] in ("--management", "--mosaic", "--config", "--hw") else None
    if len(sys.argv) == 5 and sys.argv[2] in ("--serve", "--serve-node"):
        os.umask(0o077)
        directory = Path(sys.argv[3]).resolve()
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        with (directory / "management.lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                raise SystemExit(f"management directory is already in use: {directory}") from None
            try:
                verify(Path(sys.argv[1]), directory, serve=Path(sys.argv[4]), standalone=sys.argv[2] == "--serve-node")
            finally:
                (directory / "management.json").unlink(missing_ok=True)
        raise SystemExit(0)
    if len(sys.argv) != 2 and not ptah and management is None:
        raise SystemExit("usage: qemu_kv_cluster.py DISK [--ptah | --management CLIENT TLS_FIXTURES | --mosaic CLIENT TLS_FIXTURES | --config CLIENT TLS_FIXTURES | --hw CLIENT TLS_FIXTURES | --serve DIRECTORY TLS_FIXTURES | --serve-node DIRECTORY TLS_FIXTURES]")
    with tempfile.TemporaryDirectory(prefix="detonation-kv-") as directory:
        verify(Path(sys.argv[1]), Path(directory), ptah, management, mosaic=mosaic, config_test=config_test, standalone=hw_test, hw_test=hw_test)
