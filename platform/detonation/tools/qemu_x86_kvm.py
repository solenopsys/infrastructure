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
    if len(sys.argv) != 8:
        raise SystemExit("usage: qemu_x86_kvm.py KERNEL OWNER_MCB BLK_MCB NET_MCB HW_MCB TLS_FIXTURES NODE_DIR")
    kernel, owner_mcb, blk_mcb, net_mcb, hw_mcb, tls_fixtures, node_dir = [Path(a) for a in sys.argv[1:]]
    node_dir.mkdir(parents=True, exist_ok=True)

    ram_mib = int(os.environ.get("DETONATION_QEMU_RAM_MIB", "384"))
    disk_mib = int(os.environ.get("DETONATION_QEMU_DISK_MIB", "2048"))
    disk = node_dir / "node-0.raw"
    if not disk.exists() or disk.stat().st_size < disk_mib * 1024 * 1024:
        with disk.open("wb") as f:
            f.truncate(disk_mib * 1024 * 1024)

    seed = os.urandom(32)
    epoch_ns = time.time_ns()
    app_config = b"NODE0001" + seed + struct.pack("<Q", epoch_ns)
    auth = hashlib.sha256(b"detonation-gates/v1" + seed).hexdigest()

    ca_file = node_dir / "test-ca.pem"
    ca_file.write_text(extract_ca_pem(tls_fixtures))

    # Build disk_boot.Handoff struct (528 bytes) at HANDOFF_ADDR.
    # images[0] = owner, images[1] = hw routine
    images = [
        pack_image(OWNER_ADDR, owner_mcb.stat().st_size),
        pack_image(HW_ADDR, hw_mcb.stat().st_size, endpoint=40, flags=4, set_id=40),
    ] + [pack_image(0, 0)] * (MAX_IMAGES - 2)
    options = HEAP_MIB << 8  # application_heap_mib=80, probe_storage=0
    handoff = (
        b"RVBUDDY1"
        + struct.pack("<Q", 2)
        + b"".join(images)
        + pack_image(BLK_ADDR, blk_mcb.stat().st_size)
        + struct.pack("<II", 8, options)  # scratch_lba=8 (skip 4 KiB boot-probe block)
        + pack_image(NET_ADDR, net_mcb.stat().st_size)
        + app_config
        + pack_image(HEAP_ADDR, HEAP_MIB * 1024 * 1024)
    )
    handoff_file = node_dir / "handoff.bin"
    handoff_file.write_bytes(handoff)

    # Lossless TCP-framed Ethernet link (-netdev socket,connect=...) between host
    # forwarder and QEMU microvm: zero UDP buffer drops on 1 MiB+ QUIC bursts!
    eth_srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    eth_srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    eth_srv.bind(("127.0.0.1", 0))
    eth_srv.listen(1)
    host_eth_port = eth_srv.getsockname()[1]

    udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    udp_sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 * 1024 * 1024)
    udp_sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4 * 1024 * 1024)
    udp_sock.bind(("127.0.0.1", 0))
    fwd_port = udp_sock.getsockname()[1]

    import select, threading
    closed = threading.Event()

    def forward_loop():
        eth_srv.settimeout(5.0)
        try:
            conn, _ = eth_srv.accept()
        except OSError:
            return
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        client = None
        rx_buf = bytearray()
        try:
            while not closed.is_set():
                readable, _, _ = select.select([udp_sock, conn], [], [], 0.05)
                for src in readable:
                    if src is udp_sock:
                        data, addr = udp_sock.recvfrom(65535)
                        if len(data) <= 1472:
                            client = addr
                            frame = qemu_wt_forward.wrap(data, 1)
                            conn.sendall(struct.pack("!I", len(frame)) + frame)
                    else:
                        chunk = conn.recv(65536)
                        if not chunk:
                            return
                        rx_buf.extend(chunk)
                        while len(rx_buf) >= 4:
                            flen = struct.unpack_from("!I", rx_buf, 0)[0]
                            if len(rx_buf) < 4 + flen:
                                break
                            data = bytes(rx_buf[4:4 + flen])
                            del rx_buf[:4 + flen]
                            if (client and len(data) >= 42 and data[:6] == qemu_wt_forward.GATE_MAC
                                  and data[6:12] == qemu_wt_forward.MAC_PREFIX + b"\x01"
                                  and data[34:38] == struct.pack("!HH", 4434, 4435)):
                                length = struct.unpack_from("!H", data, 38)[0]
                                if 8 <= length <= len(data) - 34:
                                    udp_sock.sendto(data[42:34 + length], client)
        finally:
            conn.close()

    fwd_thread = threading.Thread(target=forward_loop, daemon=True)
    fwd_thread.start()

    try:
        profile = {
            "address": "127.0.0.1",
            "port": fwd_port,
            "ca_file": str(ca_file.resolve()),
            "auth": auth,
            "nodes": [{
                "node": 1,
                "address": "127.0.0.1",
                "port": fwd_port,
                "ca_file": str(ca_file.resolve()),
                "auth": auth,
            }],
        }
        profile_path = node_dir / "management.json"
        profile_path.write_text(json.dumps(profile, indent=2))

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
            "-netdev", f"socket,id=net0,connect=127.0.0.1:{host_eth_port}",
            "-device", "virtio-net-device,netdev=net0,mac=52:54:00:44:54:01",
            "-device", f"loader,file={handoff_file},addr=0x{HANDOFF_ADDR:08x},force-raw=on",
            "-device", f"loader,file={owner_mcb},addr=0x{OWNER_ADDR:08x},force-raw=on",
            "-device", f"loader,file={hw_mcb},addr=0x{HW_ADDR:08x},force-raw=on",
            "-device", f"loader,file={blk_mcb},addr=0x{BLK_ADDR:08x},force-raw=on",
            "-device", f"loader,file={net_mcb},addr=0x{NET_ADDR:08x},force-raw=on",
            "-kernel", str(kernel),
        ]
        print(f"WT management endpoint on 127.0.0.1:{fwd_port} (nodes=1, arch=x86_64-kvm), profile {profile_path}", flush=True)
        proc = subprocess.Popen(cmd)
        try:
            proc.wait()
        except KeyboardInterrupt:
            proc.terminate()
            proc.wait()
    finally:
        closed.set()
        fwd_thread.join(timeout=1)
        eth_srv.close()
        udp_sock.close()


if __name__ == "__main__":
    main()
