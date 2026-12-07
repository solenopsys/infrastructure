#!/usr/bin/env python3
"""Exercise BuddyBlocks's 1 MiB RAM block and routed virtio-blk write, flush, and read."""

import subprocess
import sys
import tempfile
from pathlib import Path


BLOCK_SIZE = 4096
PAYLOAD_SIZE = 1024 * 1024


def main() -> None:
    if len(sys.argv) != 8:
        raise SystemExit("usage: qemu_disk_test.py KERNEL HW_BLOCK DRIVER_BLOCK READER_BLOCK BUDDY_MEMORY BUDDY_STORE ROUTER")

    kernel, hw, driver, reader, buddy_memory, buddy_store, router = (Path(arg).resolve() for arg in sys.argv[1:])
    for required in (kernel, hw, driver, reader, buddy_memory, buddy_store, router):
        if not required.is_file():
            raise SystemExit(f"qemu-disk-test: required file is missing: {required}")

    with tempfile.TemporaryDirectory(prefix="microcore-disk-") as temporary:
        disk = Path(temporary) / "disk.raw"
        disk.write_bytes(bytes(PAYLOAD_SIZE))
        command = [
            "qemu-system-aarch64",
            "-machine", "virt,gic-version=2",
            "-cpu", "cortex-a53",
            "-smp", "4",
            "-m", "256M",
            "-nographic",
            "-monitor", "none",
            "-serial", "stdio",
            "-global", "virtio-mmio.force-legacy=off",
            "-drive", f"if=none,id=disk0,file={disk},format=raw,cache=writeback",
            "-device", "virtio-blk-device,drive=disk0",
            "-device", f"loader,file={hw},addr=0x41000000,force-raw=on",
            "-device", f"loader,file={hw},addr=0x42000000,force-raw=on",
            "-device", f"loader,file={driver},addr=0x43000000,force-raw=on",
            "-device", f"loader,file={reader},addr=0x44000000,force-raw=on",
            "-device", f"loader,file={buddy_memory},addr=0x45000000,force-raw=on",
            "-device", f"loader,file={buddy_store},addr=0x47000000,force-raw=on",
            "-device", f"loader,file={router},addr=0x48000000,force-raw=on",
            "-kernel", str(kernel),
        ]
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=120)
        except subprocess.TimeoutExpired as error:
            if error.stdout:
                sys.stderr.write(error.stdout.decode() if isinstance(error.stdout, bytes) else error.stdout)
            if error.stderr:
                sys.stderr.write(error.stderr.decode() if isinstance(error.stderr, bytes) else error.stderr)
            raise SystemExit("qemu-disk-test: QEMU timed out")
        if result.returncode != 0 or "[microcore] BUDDY RAM+DISK PASS bytes=1048576 hash=sha256" not in result.stdout:
            sys.stderr.write(result.stdout)
            sys.stderr.write(result.stderr)
            raise SystemExit(f"qemu-disk-test: QEMU failed with status {result.returncode}")
        sys.stdout.write(result.stdout)
        print("[qemu-disk-test] BuddyBlocks grow/shrink, 1 MiB disk write/flush/read, SHA-256 verification and free PASS")


if __name__ == "__main__":
    main()
