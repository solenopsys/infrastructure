#!/usr/bin/env python3
"""Same-data block benchmark: embedded buddy C ABI vs legacy buddy-blocks HTTP."""

from __future__ import annotations

import argparse
import ctypes
import hashlib
import os
import secrets
import shutil
import signal
import socket
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LEGACY_DEFAULTS = (
    Path("/home/alexstorm/distrib/4ir/ZIG/buddy-blocks/zig-out/bin/buddy-blocks-gnu"),
    Path("/home/alexstorm/distrib/business/rd/buddy-blocks/zig-out/bin/buddy-blocks-gnu"),
)
LEGACY_LIB_DEFAULT = Path("/home/alexstorm/distrib/clarity/projects/converged-portal/back/native/bun-lmdbx/bin-libs")
PORT = 10001
OK = 0


def load_embedded_library() -> ctypes.CDLL:
    subprocess.run([ROOT.parents[1] / "tools/Z/z", "build", ".", "lib"], cwd=ROOT, check=True)
    lib = ctypes.CDLL(str(ROOT / "zig-out/z/libbuddy_c.so"))
    handle_p = ctypes.c_void_p
    byte_p = ctypes.POINTER(ctypes.c_ubyte)
    lib.buddy_store_open.argtypes = [ctypes.c_char_p, ctypes.c_uint64, ctypes.POINTER(handle_p)]
    lib.buddy_store_open.restype = ctypes.c_int
    lib.buddy_store_close.argtypes = [handle_p]
    lib.buddy_store_close.restype = None
    lib.buddy_store_put.argtypes = [handle_p, byte_p, ctypes.c_size_t, byte_p]
    lib.buddy_store_put.restype = ctypes.c_int
    lib.buddy_store_get.argtypes = [handle_p, byte_p, ctypes.POINTER(byte_p), ctypes.POINTER(ctypes.c_size_t)]
    lib.buddy_store_get.restype = ctypes.c_int
    lib.buddy_store_delete.argtypes = [handle_p, byte_p]
    lib.buddy_store_delete.restype = ctypes.c_int
    lib.buddy_buffer_free.argtypes = [byte_p]
    lib.buddy_buffer_free.restype = None
    return lib


def create_dataset() -> tuple[list[bytes], list[bytes]]:
    # Shared classes supported by both the current allocator and legacy server.
    counts = (64, 32, 16, 8, 4, 2, 1, 1)
    blocks = [secrets.token_bytes(4096 << size_class) for size_class, count in enumerate(counts) for _ in range(count)]
    hashes = [hashlib.sha256(block).digest() for block in blocks]
    return blocks, hashes


def call_embedded(lib: ctypes.CDLL, blocks: list[bytes], hashes: list[bytes]) -> tuple[float, float, float]:
    with tempfile.TemporaryDirectory(prefix="buddy-embedded-bench-") as temp:
        handle = ctypes.c_void_p()
        rc = lib.buddy_store_open(os.fsencode(Path(temp) / "store.buddy"), 8, ctypes.byref(handle))
        if rc != OK:
            raise RuntimeError(f"embedded open returned status {rc}")
        try:
            start = time.perf_counter()
            for block, expected in zip(blocks, hashes):
                data = (ctypes.c_ubyte * len(block)).from_buffer_copy(block)
                out_hash = (ctypes.c_ubyte * 32)()
                rc = lib.buddy_store_put(handle, data, len(block), out_hash)
                if rc != OK or bytes(out_hash) != expected:
                    raise RuntimeError(f"embedded put failed/status/hash mismatch: {rc}")
            put_elapsed = time.perf_counter() - start

            start = time.perf_counter()
            for block, digest in zip(blocks, hashes):
                key = (ctypes.c_ubyte * 32).from_buffer_copy(digest)
                out = ctypes.POINTER(ctypes.c_ubyte)()
                length = ctypes.c_size_t()
                rc = lib.buddy_store_get(handle, key, ctypes.byref(out), ctypes.byref(length))
                if rc != OK:
                    raise RuntimeError(f"embedded get returned status {rc}")
                try:
                    if length.value != len(block) or ctypes.string_at(out, length.value) != block:
                        raise RuntimeError("embedded get returned different block bytes")
                finally:
                    lib.buddy_buffer_free(out)
            get_elapsed = time.perf_counter() - start

            start = time.perf_counter()
            for digest in hashes:
                key = (ctypes.c_ubyte * 32).from_buffer_copy(digest)
                rc = lib.buddy_store_delete(handle, key)
                if rc != OK:
                    raise RuntimeError(f"embedded delete returned status {rc}")
            delete_elapsed = time.perf_counter() - start
            return put_elapsed, get_elapsed, delete_elapsed
        finally:
            lib.buddy_store_close(handle)


def wait_for_server(process: subprocess.Popen[bytes], timeout: float = 45.0) -> None:
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if process.poll() is not None:
            raise RuntimeError(f"legacy server exited early with code {process.returncode}")
        try:
            with socket.create_connection(("127.0.0.1", PORT), timeout=0.2):
                return
        except OSError:
            time.sleep(0.1)
    raise TimeoutError("legacy server did not start listening on port 10001")


def call_legacy(binary: Path, library_dir: Path, blocks: list[bytes], hashes: list[bytes]) -> tuple[float, float, float]:
    import requests

    managed_paths = (Path("/tmp/fastblock.data"), Path("/tmp/buddy-blocks.db"))
    leftovers = [str(path) for path in managed_paths if path.exists()]
    if leftovers:
        raise RuntimeError("refusing to overwrite legacy default storage paths: " + ", ".join(leftovers))
    with socket.socket() as probe:
        try:
            probe.bind(("127.0.0.1", PORT))
        except OSError as exc:
            raise RuntimeError(f"port {PORT} is already in use") from exc

    env = os.environ.copy()
    env["LD_LIBRARY_PATH"] = str(library_dir) + os.pathsep + env.get("LD_LIBRARY_PATH", "")
    process = subprocess.Popen([str(binary)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        wait_for_server(process)
        session = requests.Session()
        url = f"http://127.0.0.1:{PORT}/"

        start = time.perf_counter()
        for block, expected in zip(blocks, hashes):
            response = session.put(url, data=block, timeout=20)
            response.raise_for_status()
            if bytes.fromhex(response.text.strip()) != expected:
                raise RuntimeError("legacy put returned an incorrect SHA-256")
        put_elapsed = time.perf_counter() - start

        start = time.perf_counter()
        for block, digest in zip(blocks, hashes):
            response = session.get(url + digest.hex(), timeout=20)
            response.raise_for_status()
            if response.content != block:
                raise RuntimeError("legacy get returned different block bytes")
        get_elapsed = time.perf_counter() - start

        start = time.perf_counter()
        for digest in hashes:
            response = session.delete(url + digest.hex(), timeout=20)
            response.raise_for_status()
        delete_elapsed = time.perf_counter() - start
        session.close()
        return put_elapsed, get_elapsed, delete_elapsed
    finally:
        process.send_signal(signal.SIGINT)
        try:
            process.wait(timeout=20)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        for path in managed_paths:
            if path.is_dir():
                shutil.rmtree(path)
            else:
                path.unlink(missing_ok=True)


def format_row(label: str, times: tuple[float, float, float], count: int, byte_count: int) -> str:
    values = []
    for elapsed in times:
        values.extend((count / elapsed, byte_count / elapsed / (1024 * 1024)))
    return f"| {label} | {values[0]:,.0f} | {values[1]:,.1f} | {values[2]:,.0f} | {values[3]:,.1f} | {values[4]:,.0f} | {values[5]:,.1f} |"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy-bin", type=Path, help="legacy buddy-blocks-gnu executable")
    parser.add_argument("--legacy-lib-dir", type=Path, default=LEGACY_LIB_DEFAULT)
    args = parser.parse_args()
    legacy_bin = args.legacy_bin or next((path for path in LEGACY_DEFAULTS if path.exists()), None)
    if legacy_bin is None or not legacy_bin.exists():
        parser.error("legacy binary not found; pass --legacy-bin")
    if not args.legacy_lib_dir.is_dir():
        parser.error(f"legacy LMDBX library directory not found: {args.legacy_lib_dir}")

    # Both implementations receive the same random buffers, created before either store opens.
    blocks, hashes = create_dataset()
    byte_count = sum(map(len, blocks))
    lib = load_embedded_library()
    legacy_times = call_legacy(legacy_bin.resolve(), args.legacy_lib_dir.resolve(), blocks, hashes)
    embedded_times = call_embedded(lib, blocks, hashes)
    print(f"Dataset: {len(blocks)} random full blocks, classes 4 KiB–512 KiB, {byte_count / (1024 * 1024):.2f} MiB total")
    print("Application-level payload rate; sequential operations; data correctness checked; includes legacy HTTP overhead.")
    print("MiB/s uses 1 MiB = 1,048,576 bytes. No per-operation fsync.")
    print("| Implementation | put ops/s | put MiB/s | get ops/s | get MiB/s | delete ops/s | delete MiB/s-equivalent |")
    print("|---|---:|---:|---:|---:|---:|---:|")
    print(format_row("buddy embedded", embedded_times, len(blocks), byte_count))
    print(format_row("buddy-blocks legacy HTTP", legacy_times, len(blocks), byte_count))


if __name__ == "__main__":
    main()
