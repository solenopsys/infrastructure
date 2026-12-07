#!/usr/bin/env python3
"""Run the SQL frontend MCB through Microcore's router in QEMU."""

import subprocess
import sys
from pathlib import Path


def main() -> None:
    if len(sys.argv) != 5:
        raise SystemExit("usage: qemu_sql_test.py KERNEL HW_BLOCK SQL_FRONTEND ROUTER")

    kernel, hw, frontend, router = (Path(arg).resolve() for arg in sys.argv[1:])
    for required in (kernel, hw, frontend, router):
        if not required.is_file():
            raise SystemExit(f"qemu-sql-test: required file is missing: {required}")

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
        "-device", f"loader,file={hw},addr=0x41000000,force-raw=on",
        "-device", f"loader,file={hw},addr=0x42000000,force-raw=on",
        "-device", f"loader,file={frontend},addr=0x49000000,force-raw=on",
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
        raise SystemExit("qemu-sql-test: QEMU timed out")
    if result.returncode != 0 or "[microcore] SQL IPC MCB PASS tokens=4" not in result.stdout:
        sys.stderr.write(result.stdout)
        sys.stderr.write(result.stderr)
        raise SystemExit(f"qemu-sql-test: QEMU failed with status {result.returncode}")
    sys.stdout.write(result.stdout)
    print("[qemu-sql-test] SQL frontend MCB router round-trip PASS")


if __name__ == "__main__":
    main()
