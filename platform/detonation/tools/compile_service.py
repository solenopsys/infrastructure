"""Compile one trusted TypeScript service on the host. No source enters the guest."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[3]


def compile_service(source):
    transplit = os.getenv("TRANSPLIT", ROOT.parent / "business/integration/native/libs/transplit/zig-out/bin/transplit")
    compiler = os.getenv("ZRUN_COMPILER", ROOT / "libs/zRun/zig-out/bin/zrun-compile")
    js = subprocess.check_output([transplit, Path(source).read_text(), "ts"])
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "service.js"
        path.write_bytes(js)
        code = subprocess.check_output([compiler, path])
    if not code.startswith(b"ZRUNBC01") or len(code) > 4096:
        raise ValueError(f"Expected one zRun block, got {len(code)} bytes")
    return code


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: compile_service.py service.ts service.zbc")
    Path(sys.argv[2]).write_bytes(compile_service(sys.argv[1]))
