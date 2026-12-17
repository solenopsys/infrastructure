#!/usr/bin/env python3
"""Boot a standalone Detonation node on x86_64 KVM microvm with full BuddyBlocks
storage, VSR, Behemoth, Mosaic, QUIC Gates, and zRun at native hardware speed."""
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import struct
import subprocess
import sys
import time

import qemu_wt_forward

HANDOFF_ADDR = 0x0400_0000
OWNER_ADDR   = 0x0410_0000
HW_ADDR      = 0x0420_0000
BLK_ADDR     = 0x0430_0000
NET_ADDR     = 0x0440_0000
HEAP_ADDR    = 0x0800_0000
HEAP_MIB     = 80
MAX_IMAGES   = 16


def pack_image(addr: int, size: int, endpoint: int = 0, flags: int = 0, set_id: int = 0) -> bytes:
    return struct.pack("<QQHHH2x", addr, size, endpoint, flags, set_id)


def extract_ca_pem(tls_fixtures: Path) -> str:
    text = tls_fixtures.read_text()
    match = re.search(r"-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----", text)
    if not match:
        raise RuntimeError(f"Could not find test CA PEM in {tls_fixtures}")
    return "\n".join(line.lstrip().removeprefix("\\\\").strip() for line in match.group(0).splitlines()) + "\n"


def main():
    if len(sys.argv) != 9:
        raise SystemExit("usage: qemu_x86_kvm.py KERNEL OWNER_MCB BLK_MCB NET_MCB HW_MCB TLS_FIXTURES ETH_BRIDGE NODE_DIR")
    kernel, owner_mcb, blk_mcb, net_mcb, hw_mcb, tls_fixtures, eth_bridge, node_dir = [Path(a) for a in sys.argv[1:]]
    node_dir.mkdir(parents=True, exist_ok=True)

    ram_mib = int(os.environ.get("DETONATION_QEMU_RAM_MIB", "384"))
    disk_mib = int(os.environ.get("DETONATION_QEMU_DISK_MIB", "2048"))
    num_nodes = max(1, min(3, int(os.environ.get("DETONATION_KVM_NODES", "1"))))
    mode = b"MGMT0001" if num_nodes == 3 else b"NODE0001"

    ca_file = node_dir / "test-ca.pem"
    ca_file.write_text(extract_ca_pem(tls_fixtures))

    unix_sock_path = str(node_dir / "eth.sock")
    bridge_proc = subprocess.Popen(
        [str(eth_bridge), unix_sock_path, str(num_nodes)],
        stdout=subprocess.PIPE, text=True, bufsize=1,
    )
    ready_line = bridge_proc.stdout.readline().strip()
    if not ready_line.startswith("READY "):
        bridge_proc.terminate()
        raise RuntimeError(f"eth-bridge failed to start: {ready_line!r}")
    parts = ready_line.split()
    unix_sock_path = parts[1]
    fwd_ports = [int(p) for p in parts[2:]]
    if len(fwd_ports) != num_nodes:
        bridge_proc.terminate()
        raise RuntimeError(f"eth-bridge returned {len(fwd_ports)} ports, expected {num_nodes}")

    images = [
        pack_image(OWNER_ADDR, owner_mcb.stat().st_size),
        pack_image(HW_ADDR, hw_mcb.stat().st_size, endpoint=40, flags=4, set_id=40),
    ] + [pack_image(0, 0)] * (MAX_IMAGES - 2)
    options = HEAP_MIB << 8

    epoch_ns = time.time_ns()
    nodes_profile = []
    procs = []
    try:
        for i in range(num_nodes):
            disk = node_dir / f"node-{i}.raw"
            if not disk.exists() or disk.stat().st_size < disk_mib * 1024 * 1024:
                with disk.open("wb") as f:
                    f.truncate(disk_mib * 1024 * 1024)

            cfg_file = node_dir / f"node-{i}.seed"
            if cfg_file.exists() and len(cfg_file.read_bytes()) == 32:
                seed = cfg_file.read_bytes()
            else:
                seed = os.urandom(32)
                cfg_file.write_bytes(seed)

            app_config = mode + seed + struct.pack("<Q", epoch_ns)
            auth = hashlib.sha256(b"detonation-gates/v1" + seed).hexdigest()

            handoff = (
                b"RVBUDDY1"
                + struct.pack("<Q", 2)
                + b"".join(images)
                + pack_image(BLK_ADDR, blk_mcb.stat().st_size)
                + struct.pack("<II", 8, options)
                + pack_image(NET_ADDR, net_mcb.stat().st_size)
                + app_config
                + pack_image(HEAP_ADDR, HEAP_MIB * 1024 * 1024)
            )
            handoff_file = node_dir / f"handoff-{i}.bin"
            handoff_file.write_bytes(handoff)

            nodes_profile.append({
                "node": i + 1,
                "address": "127.0.0.1",
                "port": fwd_ports[i],
                "packet_size": 8192,
                "ca_file": str(ca_file.resolve()),
                "auth": auth,
            })

            cmd = [
                "qemu-system-x86_64",
                "-machine", "microvm",
                "-accel", "kvm",
                "-cpu", "host",
                "-smp", "1",
                "-m", f"{ram_mib}M",
                "-nographic", "-monitor", "none", "-serial", "stdio", "-no-reboot",
                "-global", "virtio-mmio.force-legacy=off",
                "-drive", f"if=none,id=disk0,file={disk},format=raw,cache=unsafe",
                "-device", "virtio-blk-device,drive=disk0",
                "-netdev", f"stream,id=net0,server=off,addr.type=unix,addr.path={unix_sock_path}",
                "-device", f"virtio-net-device,netdev=net0,mac=52:54:00:44:54:{i + 1:02x},host_mtu=9000",
                "-device", f"loader,file={handoff_file},addr=0x{HANDOFF_ADDR:08x},force-raw=on",
                "-device", f"loader,file={owner_mcb},addr=0x{OWNER_ADDR:08x},force-raw=on",
                "-device", f"loader,file={hw_mcb},addr=0x{HW_ADDR:08x},force-raw=on",
                "-device", f"loader,file={blk_mcb},addr=0x{BLK_ADDR:08x},force-raw=on",
                "-device", f"loader,file={net_mcb},addr=0x{NET_ADDR:08x},force-raw=on",
                "-kernel", str(kernel),
            ]
            procs.append(subprocess.Popen(cmd))

        profile = {
            "address": "127.0.0.1",
            "port": fwd_ports[0],
            "packet_size": 8192,
            "ca_file": str(ca_file.resolve()),
            "auth": nodes_profile[0]["auth"],
            "nodes": nodes_profile,
        }
        profile_path = node_dir / "management.json"
        profile_path.write_text(json.dumps(profile, indent=2))
        ports_str = ",".join(str(p) for p in fwd_ports)
        print(f"WT management endpoint on 127.0.0.1:[{ports_str}] (nodes={num_nodes}, arch=x86_64-kvm), profile {profile_path}", flush=True)
        try:
            for p in procs:
                p.wait()
        except KeyboardInterrupt:
            for p in procs:
                p.terminate()
            for p in procs:
                p.wait()
    finally:
        for p in procs:
            if p.poll() is None:
                p.terminate()
        bridge_proc.terminate()
        bridge_proc.wait(timeout=2)


if __name__ == "__main__":
    main()
