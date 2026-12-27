#!/usr/bin/env python3
"""Black-box block API test shared by buddy and buddy-blocks C ABIs."""

from __future__ import annotations

import ctypes
import hashlib
import secrets
import subprocess
import tempfile
import unittest
from pathlib import Path


BUDDY_DIR = Path(__file__).resolve().parents[1]
BUDDY_BLOCKS_DIR = BUDDY_DIR.parent / "buddy-blocks"
OK, INVALID_BLOCK_SIZE, NOT_FOUND, INTEGRITY_ERROR, IO_ERROR, NOT_IMPLEMENTED = range(6)


def configure_library(path: Path) -> ctypes.CDLL:
    lib = ctypes.CDLL(str(path))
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
    lib.buddy_store_has.argtypes = [handle_p, byte_p, ctypes.POINTER(ctypes.c_bool)]
    lib.buddy_store_has.restype = ctypes.c_int
    lib.buddy_buffer_free.argtypes = [byte_p]
    lib.buddy_buffer_free.restype = None
    return lib


def open_store(lib: ctypes.CDLL, path: Path, megabytes: int = 8) -> ctypes.c_void_p:
    handle = ctypes.c_void_p()
    status = lib.buddy_store_open(str(path).encode(), megabytes, ctypes.byref(handle))
    if status != OK:
        raise AssertionError(f"open failed with status {status}")
    return handle


class BlockStoreIntegration(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        subprocess.run([BUDDY_DIR.parents[1] / "tools/Z/z", "build", ".", "lib"], cwd=BUDDY_DIR, check=True)
        subprocess.run(["zig", "build"], cwd=BUDDY_BLOCKS_DIR, check=True)
        cls.buddy = configure_library(BUDDY_DIR / "zig-out/z/libbuddy_c.so")
        cls.baseline = configure_library(BUDDY_BLOCKS_DIR / "zig-out/lib/libbuddy_blocks_c.so")

        # Generate every whole block up front, before opening either store.
        counts_by_class = (64, 32, 16, 8, 4, 2, 1, 1, 1)
        sizes = [1 << (12 + size_class) for size_class, count in enumerate(counts_by_class) for _ in range(count)]
        cls.blocks = [(size, secrets.token_bytes(size)) for size in sizes]
        cls.hashes = [hashlib.sha256(block).digest() for _, block in cls.blocks]
        cls.invalid_block = secrets.token_bytes(3072)

    def _put(self, lib: ctypes.CDLL, handle: ctypes.c_void_p, block: bytes) -> tuple[int, bytes]:
        source = (ctypes.c_ubyte * len(block)).from_buffer_copy(block)
        digest = (ctypes.c_ubyte * 32)()
        status = lib.buddy_store_put(handle, source, len(block), digest)
        return status, bytes(digest)

    def _get(self, lib: ctypes.CDLL, handle: ctypes.c_void_p, digest: bytes) -> tuple[int, bytes | None]:
        key = (ctypes.c_ubyte * 32).from_buffer_copy(digest)
        out = ctypes.POINTER(ctypes.c_ubyte)()
        length = ctypes.c_size_t()
        status = lib.buddy_store_get(handle, key, ctypes.byref(out), ctypes.byref(length))
        if status != OK:
            return status, None
        try:
            return status, ctypes.string_at(out, length.value)
        finally:
            lib.buddy_buffer_free(out)

    def test_random_full_blocks_persist_read_and_delete(self) -> None:
        with tempfile.TemporaryDirectory(prefix="buddy-python-it-") as temp:
            path = Path(temp) / "store.buddy"
            handle = open_store(self.buddy, path)
            try:
                for (size, block), expected_hash in zip(self.blocks, self.hashes):
                    self.assertIn(size, (4096, 8192, 16384, 32768, 65536, 131072, 262144, 524288, 1048576))
                    status, actual_hash = self._put(self.buddy, handle, block)
                    self.assertEqual(status, OK)
                    self.assertEqual(actual_hash, expected_hash)
                status, _ = self._put(self.buddy, handle, self.invalid_block)
                self.assertEqual(status, INVALID_BLOCK_SIZE)
            finally:
                self.buddy.buddy_store_close(handle)

            handle = open_store(self.buddy, path)
            try:
                for (_, expected), digest in zip(self.blocks, self.hashes):
                    status, actual = self._get(self.buddy, handle, digest)
                    self.assertEqual(status, OK)
                    self.assertEqual(actual, expected)

                for index in range(0, len(self.hashes), 2):
                    key = (ctypes.c_ubyte * 32).from_buffer_copy(self.hashes[index])
                    self.assertEqual(self.buddy.buddy_store_delete(handle, key), OK)
                for index, digest in enumerate(self.hashes):
                    key = (ctypes.c_ubyte * 32).from_buffer_copy(digest)
                    present = ctypes.c_bool()
                    self.assertEqual(self.buddy.buddy_store_has(handle, key, ctypes.byref(present)), OK)
                    self.assertEqual(present.value, index % 2 == 1)
            finally:
                self.buddy.buddy_store_close(handle)

    def test_buddy_blocks_exports_same_abi_and_reports_current_stub(self) -> None:
        with tempfile.TemporaryDirectory(prefix="buddy-blocks-api-") as temp:
            handle = open_store(self.baseline, Path(temp) / "baseline.dat")
            try:
                bad_status, _ = self._put(self.baseline, handle, self.invalid_block)
                self.assertEqual(bad_status, INVALID_BLOCK_SIZE)
                good_status, _ = self._put(self.baseline, handle, self.blocks[0][1])
                self.assertEqual(good_status, NOT_IMPLEMENTED)
                key = (ctypes.c_ubyte * 32).from_buffer_copy(self.hashes[0])
                out = ctypes.POINTER(ctypes.c_ubyte)()
                length = ctypes.c_size_t()
                self.assertEqual(self.baseline.buddy_store_get(handle, key, ctypes.byref(out), ctypes.byref(length)), NOT_IMPLEMENTED)
                self.assertEqual(self.baseline.buddy_store_delete(handle, key), NOT_IMPLEMENTED)
                present = ctypes.c_bool()
                self.assertEqual(self.baseline.buddy_store_has(handle, key, ctypes.byref(present)), NOT_IMPLEMENTED)
            finally:
                self.baseline.buddy_store_close(handle)


if __name__ == "__main__":
    unittest.main(verbosity=2)
