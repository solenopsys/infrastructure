#!/usr/bin/env python3
"""Measure 4 KiB block put/get rates on the embedded buddy store."""

from __future__ import annotations

import argparse
import ctypes
import hashlib
import os
import secrets
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BLOCK_SIZE = 4096


class ProfileStats(ctypes.Structure):
    _fields_ = [
        ("allocator_ns", ctypes.c_uint64),
        ("allocator_ops", ctypes.c_uint64),
        ("hash_ns", ctypes.c_uint64),
        ("hash_ops", ctypes.c_uint64),
        ("tree_read_ns", ctypes.c_uint64),
        ("tree_read_ops", ctypes.c_uint64),
        ("payload_read_ns", ctypes.c_uint64),
        ("payload_read_ops", ctypes.c_uint64),
        ("tree_write_ns", ctypes.c_uint64),
        ("tree_write_ops", ctypes.c_uint64),
        ("payload_write_ns", ctypes.c_uint64),
        ("payload_write_ops", ctypes.c_uint64),
        ("header_write_ns", ctypes.c_uint64),
        ("header_write_ops", ctypes.c_uint64),
    ]


def load_library(optimize: str) -> ctypes.CDLL:
    subprocess.run([ROOT.parents[1] / "tools/Z/z", "build", ".", "lib", f"-Doptimize={optimize}"], cwd=ROOT, check=True)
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
    lib.buddy_buffer_free.argtypes = [byte_p]
    lib.buddy_buffer_free.restype = None
    lib.buddy_store_profile_enable.argtypes = [handle_p, ctypes.c_bool]
    lib.buddy_store_profile_enable.restype = ctypes.c_int
    lib.buddy_store_profile_reset.argtypes = [handle_p]
    lib.buddy_store_profile_reset.restype = ctypes.c_int
    lib.buddy_store_profile_snapshot.argtypes = [handle_p, ctypes.POINTER(ProfileStats)]
    lib.buddy_store_profile_snapshot.restype = ctypes.c_int
    return lib


def rates(count: int, byte_count: int, elapsed: float) -> tuple[float, float]:
    return count / elapsed, byte_count / elapsed / (1024 * 1024)


def profile_snapshot(lib: ctypes.CDLL, handle: ctypes.c_void_p) -> ProfileStats:
    result = ProfileStats()
    rc = lib.buddy_store_profile_snapshot(handle, ctypes.byref(result))
    if rc != 0:
        raise RuntimeError(f"profile snapshot returned status {rc}")
    return result


def print_profile(label: str, stats: ProfileStats, wall_seconds: float) -> None:
    categories = (
        ("allocator", stats.allocator_ns, stats.allocator_ops),
        ("SHA-256", stats.hash_ns, stats.hash_ops),
        ("tree reads", stats.tree_read_ns, stats.tree_read_ops),
        ("payload reads", stats.payload_read_ns, stats.payload_read_ops),
        ("tree writes", stats.tree_write_ns, stats.tree_write_ops),
        ("payload writes", stats.payload_write_ns, stats.payload_write_ops),
        ("header writes", stats.header_write_ns, stats.header_write_ops),
    )
    measured_ns = sum(ns for _, ns, _ in categories)
    print(f"\n{label} internal profile (category timings are cumulative):")
    print("| Component | calls | total ms | avg us/call |")
    print("|---|---:|---:|---:|")
    for name, ns, calls in categories:
        average_us = ns / calls / 1_000 if calls else 0
        print(f"| {name} | {calls:,} | {ns / 1_000_000:.3f} | {average_us:.3f} |")
    other_ns = max(0, int(wall_seconds * 1_000_000_000) - measured_ns)
    print(f"| other Store/API work (derived) | — | {other_ns / 1_000_000:.3f} | — |")


def block_stat_path(root: Path) -> Path | None:
    try:
        device = os.stat(root).st_dev
        major, minor = os.major(device), os.minor(device)
        device_path = Path(f"/sys/dev/block/{major}:{minor}").resolve()
        candidates = []
        for stat_file in Path("/sys/block").glob("*/stat"):
            block_path = stat_file.parent.resolve()
            if block_path == device_path or block_path in device_path.parents:
                candidates.append((len(block_path.parts), stat_file))
        if candidates:
            return max(candidates)[1]

        # Btrfs can report a synthetic st_dev that does not map to the
        # underlying partition; resolve the mounted source in that case.
        source = subprocess.run(
            ["findmnt", "-nro", "SOURCE", "-T", str(root)],
            check=True,
            capture_output=True,
            text=True,
        ).stdout.strip().split("[", 1)[0]
        source_path = Path("/sys/class/block") / Path(source).name
        source_device = source_path.resolve()
        candidates = []
        for stat_file in Path("/sys/block").glob("*/stat"):
            block_path = stat_file.parent.resolve()
            if block_path == source_device or block_path in source_device.parents:
                candidates.append((len(block_path.parts), stat_file))
        return max(candidates)[1] if candidates else None
    except (OSError, subprocess.SubprocessError):
        return None


def block_stat(stat_file: Path | None) -> tuple[int, int, int, int] | None:
    if stat_file is None:
        return None
    try:
        values = [int(value) for value in stat_file.read_text().split()]
        # Linux block stats: completed reads, sectors read, completed writes, sectors written.
        return values[0], values[2], values[4], values[6]
    except (OSError, ValueError, IndexError):
        return None


def block_delta(
    before: tuple[int, int, int, int] | None,
    after: tuple[int, int, int, int] | None,
) -> tuple[int, int, int, int] | None:
    if before is None or after is None:
        return None
    return tuple(end - start for start, end in zip(before, after))  # type: ignore[return-value]


def print_device_delta(
    label: str,
    delta: tuple[int, int, int, int] | None,
    elapsed: float,
) -> None:
    if delta is None:
        print(f"| {label} | unavailable |")
        return
    read_ops, read_sectors, write_ops, write_sectors = delta
    read_mib = read_sectors * 512 / (1024 * 1024)
    write_mib = write_sectors * 512 / (1024 * 1024)
    print(
        f"| {label} | read {read_ops:,} ops / {read_ops / elapsed:,.0f} ops/s / {read_mib:.1f} MiB; "
        f"write {write_ops:,} ops / {write_ops / elapsed:,.0f} ops/s / {write_mib:.1f} MiB |"
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mib", type=int, default=100, help="payload size in MiB (default: 100)")
    parser.add_argument(
        "--optimize",
        choices=("Debug", "ReleaseFast", "ReleaseSafe", "ReleaseSmall"),
        default="ReleaseFast",
        help="Zig optimization mode (default: ReleaseFast)",
    )
    parser.add_argument("--no-profile", action="store_true", help="measure rates without internal timing counters")
    args = parser.parse_args()
    if args.mib < 1:
        parser.error("--mib must be at least 1")

    byte_count = args.mib * 1024 * 1024
    if byte_count % BLOCK_SIZE:
        parser.error("payload MiB must be an integer")
    count = byte_count // BLOCK_SIZE
    initial_mib = max(512, args.mib * 3 + 16)

    started = time.perf_counter()
    blocks = [secrets.token_bytes(BLOCK_SIZE) for _ in range(count)]
    hashes = [hashlib.sha256(block).digest() for block in blocks]
    prepare_elapsed = time.perf_counter() - started

    lib = load_library(args.optimize)
    device_stat = block_stat_path(ROOT)
    # Keep the benchmark file on the same mounted filesystem as the project.
    with tempfile.TemporaryDirectory(prefix=".buddy-4k-bench-", dir=ROOT) as temp:
        store_path = Path(temp) / "blocks.buddy"
        handle = ctypes.c_void_p()
        rc = lib.buddy_store_open(os.fsencode(store_path), initial_mib, ctypes.byref(handle))
        if rc != 0:
            raise RuntimeError(f"buddy_store_open returned status {rc}")
        try:
            profile_enabled = not args.no_profile
            if lib.buddy_store_profile_enable(handle, profile_enabled) != 0:
                raise RuntimeError("could not enable Store profiling")
            put_device_before = block_stat(device_stat)
            started = time.perf_counter()
            for block, expected in zip(blocks, hashes):
                source = (ctypes.c_ubyte * BLOCK_SIZE).from_buffer_copy(block)
                digest = (ctypes.c_ubyte * 32)()
                rc = lib.buddy_store_put(handle, source, BLOCK_SIZE, digest)
                if rc != 0 or bytes(digest) != expected:
                    raise RuntimeError(f"put failed or returned wrong hash (status {rc})")
            put_elapsed = time.perf_counter() - started
            put_device = block_delta(put_device_before, block_stat(device_stat))
            put_profile = profile_snapshot(lib, handle) if profile_enabled else None

            fd = os.open(store_path, os.O_RDWR)
            try:
                sync_device_before = block_stat(device_stat)
                started = time.perf_counter()
                os.fsync(fd)
                sync_elapsed = time.perf_counter() - started
                sync_device = block_delta(sync_device_before, block_stat(device_stat))
                cache_advice = "unavailable"
                if hasattr(os, "posix_fadvise") and hasattr(os, "POSIX_FADV_DONTNEED"):
                    os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
                    cache_advice = "POSIX_FADV_DONTNEED requested (best effort)"
            finally:
                os.close(fd)
            writeback_device = block_delta(put_device_before, block_stat(device_stat))

            if profile_enabled and lib.buddy_store_profile_reset(handle) != 0:
                raise RuntimeError("could not reset Store profiling counters")
            get_device_before = block_stat(device_stat)
            started = time.perf_counter()
            for block, expected in zip(blocks, hashes):
                key = (ctypes.c_ubyte * 32).from_buffer_copy(expected)
                output = ctypes.POINTER(ctypes.c_ubyte)()
                output_len = ctypes.c_size_t()
                rc = lib.buddy_store_get(handle, key, ctypes.byref(output), ctypes.byref(output_len))
                if rc != 0:
                    raise RuntimeError(f"get failed (status {rc})")
                try:
                    if output_len.value != BLOCK_SIZE or ctypes.string_at(output, BLOCK_SIZE) != block:
                        raise RuntimeError("get returned incorrect block bytes")
                finally:
                    lib.buddy_buffer_free(output)
            get_elapsed = time.perf_counter() - started
            get_device = block_delta(get_device_before, block_stat(device_stat))
            get_profile = profile_snapshot(lib, handle) if profile_enabled else None
        finally:
            lib.buddy_store_close(handle)

        allocated_bytes = store_path.stat().st_blocks * 512

    put_ops, put_mib_s = rates(count, byte_count, put_elapsed)
    durable_ops, durable_mib_s = rates(count, byte_count, put_elapsed + sync_elapsed)
    get_ops, get_mib_s = rates(count, byte_count, get_elapsed)
    print(f"Dataset: {count:,} unique random 4 KiB blocks; payload {byte_count / (1024 * 1024):.1f} MiB")
    print(f"Preparation (random data + SHA-256, excluded from rates): {prepare_elapsed:.3f} s")
    print(f"Store: {initial_mib} MiB managed file on {ROOT}")
    print(f"Zig optimization mode: {args.optimize}")
    print("API path: in-process ctypes -> libbuddy_c.so -> embedded Store; no network")
    print(f"Internal profiling: {'enabled' if not args.no_profile else 'disabled'}")
    print("All get results were compared byte-for-byte with the generated blocks.")
    print(f"Read cache: {cache_advice}; cache eviction is advisory and not guaranteed.")
    print(f"Allocated file space before cleanup: {allocated_bytes / (1024 * 1024):.1f} MiB")
    print(f"Linux block device counters: {device_stat.parent.name if device_stat else 'unavailable'} (whole device; other activity may contribute)")
    print("| Stage | ops/s | MiB/s | Elapsed |")
    print("|---|---:|---:|---:|")
    print(f"| put calls | {put_ops:,.0f} | {put_mib_s:,.1f} | {put_elapsed:.3f} s |")
    print(f"| put + one fsync | {durable_ops:,.0f} | {durable_mib_s:,.1f} | {put_elapsed + sync_elapsed:.3f} s |")
    print(f"| fsync only | — | — | {sync_elapsed:.3f} s |")
    print(f"| get + integrity check | {get_ops:,.0f} | {get_mib_s:,.1f} | {get_elapsed:.3f} s |")
    print("Rates use 1 MiB = 1,048,576 bytes. Sequential caller, queue depth one; no per-operation fsync.")
    print("\n| Device-counter interval | Block-layer delta |")
    print("|---|---|")
    print_device_delta("put calls", put_device, put_elapsed)
    print_device_delta("fsync", sync_device, sync_elapsed)
    print_device_delta("put + fsync combined", writeback_device, put_elapsed + sync_elapsed)
    print_device_delta("get calls", get_device, get_elapsed)
    if put_profile is not None and get_profile is not None:
        print_profile("Put phase", put_profile, put_elapsed)
        print_profile("Get phase", get_profile, get_elapsed)


if __name__ == "__main__":
    main()
