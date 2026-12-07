#!/usr/bin/env python3
"""Wrap a zRun artifact in the Microcore ZBD1 input/output block format."""

import struct
import sys
from pathlib import Path


HEADER = struct.Struct("<4sIII")
MAGIC = b"ZBD1"
OUTPUT_CAPACITY = 4096


def main() -> None:
    if len(sys.argv) not in (3, 4):
        raise SystemExit("usage: pack_zbd.py INPUT.zbc OUTPUT.zbd [OUTPUT_CAPACITY]")
    source = Path(sys.argv[1])
    destination = Path(sys.argv[2])
    output_capacity = int(sys.argv[3]) if len(sys.argv) == 4 else OUTPUT_CAPACITY
    artifact = source.read_bytes()
    if not artifact or len(artifact) > 0xFFFFFFFF:
        raise SystemExit("pack_zbd: artifact size is invalid")
    if output_capacity < 1 or output_capacity > 0xFFFFFFFF:
        raise SystemExit("pack_zbd: output capacity is invalid")
    destination.write_bytes(HEADER.pack(MAGIC, len(artifact), output_capacity, 0) + artifact + bytes(output_capacity))


if __name__ == "__main__":
    main()
