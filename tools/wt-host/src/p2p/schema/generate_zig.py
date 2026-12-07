#!/usr/bin/env python3
"""Generate the WT Cap'n Proto struct layout table using the capnp compiler."""
from __future__ import annotations
import pathlib
import re
import subprocess
import sys

schema = pathlib.Path(__file__).with_name("p2p.capnp")
out = pathlib.Path(__file__).with_name("generated.zig")
proc = subprocess.run(
    ["capnp", "compile", "-ocapnp", str(schema)],
    check=True,
    text=True,
    capture_output=True,
)
layouts = re.findall(r"^struct ([A-Za-z_][A-Za-z0-9_]*) @[^\n]*\{  # (\d+) bytes, (\d+) ptrs", proc.stdout, re.M)
if not layouts:
    raise SystemExit("capnp emitted no struct layout annotations")
lines = [
    "//! Generated from p2p.capnp by generate_zig.py. Do not edit by hand.",
    "pub const Layout = struct { data_words: u16, pointer_words: u16 };",
]
for name, data_bytes, pointer_words in layouts:
    data_words = (int(data_bytes) + 7) // 8
    lines.append(f"pub const {name} = Layout{{ .data_words = {data_words}, .pointer_words = {pointer_words} }};")
out.write_text("\n".join(lines) + "\n")
print(f"generated {out} ({len(layouts)} structs)")
