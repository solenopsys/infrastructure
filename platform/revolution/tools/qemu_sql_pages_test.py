#!/usr/bin/env python3
"""Exercise SQL page acquire/release through buddy-memory, router and virtio-blk."""

import subprocess
import sys
import tempfile
from pathlib import Path


def main() -> None:
    if len(sys.argv) != 8:
        raise SystemExit("usage: qemu_sql_pages_test.py KERNEL HW_BLOCK DRIVER BUDDY_MEMORY SQL_PAGES ROUTER SQL_ENGINE")

    kernel, hw, driver, buddy, pages, router, sql_engine = (Path(arg).resolve() for arg in sys.argv[1:8])
    for required in (kernel, hw, driver, buddy, pages, router, sql_engine):
        if not required.is_file():
            raise SystemExit(f"qemu-sql-pages-test: required file is missing: {required}")

    with tempfile.TemporaryDirectory(prefix="microcore-sql-pages-") as temporary:
        disk = Path(temporary) / "disk.raw"
        image = bytearray(1024 * 1024)
        image[:14] = b"SQL-PAGE-ZERO\n"
        # Small relational database page graph:
        # root page 10 -> catalog page 11 -> table page 12 + index page 13.
        def put_u32(page_number: int, offset: int, value: int) -> None:
            start = page_number * 4096 + offset
            image[start : start + 4] = value.to_bytes(4, "little")

        image[10 * 4096 : 10 * 4096 + 4] = b"MGR1"
        put_u32(10, 4, 1)   # format version
        put_u32(10, 8, 11)  # catalog root page

        image[11 * 4096 : 11 * 4096 + 4] = b"CAT1"
        put_u32(11, 4, 1)   # table count
        put_u32(11, 8, 12)  # table data root
        put_u32(11, 12, 13) # index root
        put_u32(11, 16, 5)  # table name length
        image[11 * 4096 + 20 : 11 * 4096 + 25] = b"items"

        image[12 * 4096 : 12 * 4096 + 4] = b"TAB1"
        put_u32(12, 4, 2)   # row count
        put_u32(12, 8, 1)   # row 0: id
        put_u32(12, 12, 42) # row 0: value
        put_u32(12, 16, 2)  # row 1: id
        put_u32(12, 20, 99) # row 1: value

        image[13 * 4096 : 13 * 4096 + 4] = b"IDX1"
        put_u32(13, 4, 2)   # index entry count
        put_u32(13, 8, 1)   # key 1
        put_u32(13, 12, 0)  # points to row 0
        put_u32(13, 16, 2)  # key 2
        put_u32(13, 20, 1)  # points to row 1
        disk.write_bytes(image)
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
            "-drive", f"if=none,id=disk0,file={disk},format=raw",
            "-device", "virtio-blk-device,drive=disk0",
            "-device", f"loader,file={hw},addr=0x41000000,force-raw=on",
            "-device", f"loader,file={hw},addr=0x42000000,force-raw=on",
            "-device", f"loader,file={driver},addr=0x43000000,force-raw=on",
            "-device", f"loader,file={buddy},addr=0x45000000,force-raw=on",
            "-device", f"loader,file={router},addr=0x48000000,force-raw=on",
            "-device", f"loader,file={pages},addr=0x4a000000,force-raw=on",
            "-device", f"loader,file={sql_engine},addr=0x4b000000,force-raw=on",
            "-kernel", str(kernel),
        ]
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=120)
        except subprocess.TimeoutExpired as error:
            if error.stdout:
                sys.stderr.write(error.stdout.decode() if isinstance(error.stdout, bytes) else error.stdout)
            if error.stderr:
                sys.stderr.write(error.stderr.decode() if isinstance(error.stderr, bytes) else error.stderr)
            raise SystemExit("qemu-sql-pages-test: QEMU timed out")
        expected = (
            "[microcore] SQL BLOCK GRAPH PASS pages=4 rows=2 index=2 update=durable reload=ok",
            "[microcore] SQL ENGINE MCB PASS threads=0 create+insert+select=2 block-pages=2 disk-reload+select=2",
            "[microcore] SQL PAGES IPC PASS read=4096 stale-lease=denied pinned-flush=busy write+flush=persisted release=ok",
        )
        if result.returncode != 0 or any(marker not in result.stdout for marker in expected):
            sys.stderr.write(result.stdout)
            sys.stderr.write(result.stderr)
            raise SystemExit(f"qemu-sql-pages-test: QEMU failed with status {result.returncode}")
        sys.stdout.write(result.stdout)
        print("[qemu-sql-pages-test] SQLite MCB through sql-pages + virtio-blk PASS")


if __name__ == "__main__":
    main()
