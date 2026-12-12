"""Verify blocks across separate launches of the persistent local cluster."""

import base64
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib


def has_buddy_block(image_file, base, digest, payload):
    roots = []
    for slot in (0, 1):
        image_file.seek(base + slot * 512)
        header = image_file.read(64)
        magic, version, root, generation, checksum = struct.unpack("<8sH6xQ8xQI20x", header)
        if magic == b"BUDDYBLK" and version == 2 and checksum == zlib.crc32(header[:40] + b"\0" * 4 + header[44:]):
            roots.append((generation, root))
    root = max(roots)[1] if roots else 0
    for _ in range(257):
        if root == 0:
            return False
        slot = root & 0x1ff
        image_file.seek(base + (root & ~0xfff))
        page = image_file.read(4096)
        if root & (1 << 9):
            data, = struct.unpack_from("<Q", page, 16 + slot * 8)
            image_file.seek(base + (data & ~0xfff))
            return image_file.read(len(payload)) == payload
        bit = page[16 + 2 * 240 * 8 + slot]
        side = (digest[bit // 8] >> (7 - bit % 8)) & 1
        root, = struct.unpack_from("<Q", page, 16 + (side * 240 + slot) * 8)
    raise AssertionError("Buddy tree does not terminate")


@contextmanager
def cluster(command, directory, ram_mib, port):
    profile_file = directory / "management.json"
    log = directory / f"launch-{ram_mib}.log"
    environment = {
        **os.environ,
        "DETONATION_QEMU_RAM_MIB": str(ram_mib),
        "DETONATION_QEMU_MANAGEMENT_PORT": str(port),
        "DETONATION_QEMU_MANAGEMENT_ADDRESS": "127.0.0.2",
    }
    with log.open("w") as output, subprocess.Popen(command, env=environment, stdout=output, stderr=subprocess.STDOUT) as service:
        try:
            deadline = time.monotonic() + 60
            while service.poll() is None and time.monotonic() < deadline:
                try:
                    profile = json.loads(profile_file.read_text())
                    break
                except (FileNotFoundError, json.JSONDecodeError):
                    time.sleep(0.25)
            else:
                raise RuntimeError(f"Persistent cluster failed to start:\n{log.read_text()}")
            yield profile
        finally:
            if service.poll() is None:
                service.terminate()
                try:
                    service.wait(timeout=20)
                except subprocess.TimeoutExpired:
                    service.kill()
                    raise
        if service.returncode != 0 or profile_file.exists():
            raise RuntimeError(f"Persistent cluster failed to stop:\n{log.read_text()}")


def call(client, profile, method, args, expected):
    command = [client, str(profile["port"]), profile["ca_file"], "mosaic", method, json.dumps(args)]
    environment = {**os.environ, "DETONATION_TEST_TOKEN": profile["auth"], "DETONATION_TEST_ADDRESS": profile["address"]}
    deadline = time.monotonic() + 55
    while True:
        result = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=16)
        reply = json.loads(result.stdout) if result.returncode == 0 else {}
        if all(reply.get(key) == value for key, value in expected.items()):
            return
        if time.monotonic() >= deadline:
            raise RuntimeError(f"Mosaic {method} failed: {reply or result.stderr}")
        time.sleep(0.5)


def main(image, client, fixtures):
    while True:
        block = os.urandom(4096)
        block_hash = hashlib.sha256(block).digest()
        if block_hash[0] % 3 == 1:
            break
    digest = block_hash.hex()
    encoded = base64.b64encode(block).decode()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as reservation:
        reservation.bind(("127.0.0.2", 0))
        port = reservation.getsockname()[1]
    with tempfile.TemporaryDirectory(prefix="detonation-persistent-") as state:
        directory = Path(state)
        launcher = Path(__file__).with_name("qemu_kv_cluster.py")
        command = [sys.executable, launcher, image, "--serve", state, fixtures]
        with cluster(command, directory, 256, port) as first:
            assert (first["address"], first["port"]) == ("127.0.0.2", port)
            duplicate = subprocess.run(command, capture_output=True, text=True, timeout=5)
            assert duplicate.returncode != 0 and "already in use" in duplicate.stderr, duplicate.stderr
            call(client, first, "put", [encoded, "2"], {"hash": digest, "replicas": 2, "nodes": [1, 2]})
        disks = {disk.name: disk.stat().st_ino for disk in directory.glob("node-*.raw")}
        assert len(disks) == 3
        buddy_extent = 160 * 1024 * 1024
        populated = []
        for disk in directory.glob("node-*.raw"):
            with disk.open("rb") as image_file:
                if has_buddy_block(image_file, buddy_extent, bytes.fromhex(digest), block):
                    populated.append(disk)
        assert len(populated) == 2, "Expected two replicas in the native Buddy extents"
        with cluster(command, directory, 512, port) as second:
            assert second["auth"] == first["auth"], "Management token changed on restart"
            assert (second["address"], second["port"]) == ("127.0.0.2", port)
            call(client, second, "get", [digest], {"hash": digest, "data": encoded})
        assert disks == {disk.name: disk.stat().st_ino for disk in directory.glob("node-*.raw")}
        # Recreate the old layout on this disposable cluster while keeping VSR's
        # placement records. A restart must grow the disks and find the old replicas.
        legacy_base = (64 + 64 + 16) * 1024 * 1024 + 4096
        stride = 512 + len(block)
        slots = (buddy_extent - legacy_base) // stride
        legacy_offset = legacy_base + int.from_bytes(bytes.fromhex(digest)[:8], "little") % slots * stride
        for disk in directory.glob("node-*.raw"):
            with disk.open("r+b") as image_file:
                if disk in populated:
                    image_file.seek(legacy_offset)
                    image_file.write((b"MOSAIC01" + bytes.fromhex(digest)).ljust(512, b"\0"))
                    image_file.write(block)
                image_file.truncate(buddy_extent)
        with cluster(command, directory, 256, port) as upgraded:
            assert upgraded["auth"] == first["auth"], "Management token changed on upgrade"
            call(client, upgraded, "get", [digest], {"hash": digest, "data": encoded})
            assert all(disk.stat().st_size > buddy_extent for disk in directory.glob("node-*.raw"))
        for ram_mib in (255, 513):
            environment = {**os.environ, "DETONATION_QEMU_RAM_MIB": str(ram_mib)}
            rejected = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=5)
            assert rejected.returncode != 0 and "256–512 MiB" in rejected.stderr, rejected.stderr
        disk = directory / "node-2.raw"
        disk.rename(directory / "detached.raw")
        environment = {**os.environ, "DETONATION_QEMU_RAM_MIB": "256"}
        rejected = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=5)
        assert rejected.returncode != 0 and "disk set is incomplete" in rejected.stderr, rejected.stderr
        assert not disk.exists()
    print("QEMU PERSISTENT PASS: native Buddy replicas, verified restart and legacy disk upgrade")


if __name__ == "__main__":
    main(*sys.argv[1:])
