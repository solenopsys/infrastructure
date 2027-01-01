"""Host tests. No compiler, VM, or existing node required."""
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from boot import signature
from boot.index import Index
from boot.store import CHUNK, ROLES, Store, publish
from os_update import command


def kernel(marker):
    data = bytearray(CHUNK + 32)
    data[:6] = b"\x7fELF\x02\x01"
    struct.pack_into("<HHIQQ", data, 16, 2, 62, 1, 0x100000, 64)
    struct.pack_into("<HH", data, 54, 56, 1)
    struct.pack_into("<IIQQQQQQ", data, 64, 1, 5, 0, 0x100000, 0x100000, 4096, 4096, 4096)
    data[-1] = marker
    return data


class BootTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.node = Path(tmp.name)
        self.store = Store(self.node / "boot")
        self.index = Index(self.store)
        mcb = self.node / "image.mcb"
        mcb.write_bytes(struct.pack("<4sHHHHIIIII", b"MCB1", 1, 32, 2, 1, 1, 1, 0, 1, 0) + b"x")
        self.elf = self.node / "kernel"
        self.elf.write_bytes(kernel(1))
        self.files = {role: self.elf if role == "kernel" else mcb for role in ROLES}
        self.a = self.store.stage(self.files)
        self.index.initialize(self.a)
        self.elf.write_bytes(kernel(2))
        self.b = self.store.stage({"kernel": self.elf}, self.a)

    def test_stage_deduplicates_and_does_not_select(self):
        self.assertEqual(self.index.select(), (self.a, None))
        self.assertNotEqual(self.a, self.b)
        a, b = map(self.store.manifest, (self.a, self.b))
        self.assertEqual(a["kernel"]["chunks"][0], b["kernel"]["chunks"][0])
        self.assertEqual(a["disk"], b["disk"])
        self.elf.unlink()
        self.store.resolve(self.b, self.node)
        self.assertEqual(self.elf.read_bytes(), kernel(2))

    def test_commit_and_manual_rollback(self):
        self.index.arm(self.b, 1)
        with self.assertRaises(ValueError):
            self.index.arm(self.b, 1)
        version, attempt = self.index.select()
        self.assertEqual(version, self.b)
        unconfirmed = self.index.state["trial"]
        for args in [(self.a, attempt, 3), (self.b, "stale", 3), (self.b, attempt, 2)]:
            with self.assertRaises(ValueError):
                self.index.confirm(*args)
        self.index.confirm(version, attempt, 3)
        self.assertNotEqual(unconfirmed, self.index.state["stable"])
        self.assertEqual(Index(self.store).select(), (self.b, None))
        with self.assertRaises(ValueError):
            self.index.arm(self.a, 1)
        self.index.arm(self.index.version("previous"), 4)
        self.index.confirm(*self.index.select(), 6)
        self.assertEqual(self.index.select(), (self.a, None))
        self.assertEqual(self.index.version("previous"), self.b)

    def test_one_attempt_even_after_torn_copy(self):
        self.index.arm(self.b, 1)
        _, attempt = self.index.select()
        self.index.slots[1].write_bytes(b"torn")
        self.assertEqual(self.index.select(), (self.a, None))
        self.assertIn("interrupted", self.index.state["result"])
        with self.assertRaises(ValueError):
            self.index.confirm(self.b, attempt, 3)
        self.assertEqual(self.index.select(), (self.a, None))

    def test_first_copy_durable_before_interrupted_mirror(self):
        self.index.arm(self.b, 1)

        def interrupt(path, data):
            if path == self.index.slots[1]:
                raise OSError("interrupted mirror")
            publish(path, data)

        with patch("boot.index.publish", interrupt), self.assertRaises(OSError):
            self.index.select()
        self.assertEqual(Index(self.store).select(), (self.a, None))

    def test_corruption_before_and_after_arm(self):
        key = self.store.manifest(self.b)["kernel"]["chunks"][-1]
        path = self.store.blocks / key
        old = path.read_bytes()
        path.unlink()
        with self.assertRaises(FileNotFoundError):
            self.index.arm(self.b, 1)
        path.write_bytes(old)
        self.index.arm(self.b, 1)
        path.write_bytes(b"broken")
        self.assertEqual(self.index.select(), (self.a, None))
        self.assertIn("corrupt", self.index.state["result"])

    def test_damaged_stable_and_both_index_copies(self):
        self.index.arm(self.b, 1)
        self.index.confirm(*self.index.select(), 3)
        (self.store.blocks / self.b).unlink()
        self.assertEqual(self.index.select(), (self.a, None))
        for path in self.index.slots:
            path.write_bytes(b"broken")
        with self.assertRaisesRegex(ValueError, "recovery"):
            self.index.select()

    def test_signed_import_and_tampering(self):
        try:
            from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
            from cryptography.hazmat.primitives import serialization as ser
        except ImportError:
            self.skipTest("optional cryptography package missing")
        key = Ed25519PrivateKey.generate()
        private = self.node / "sign.pem"
        public = self.node / "key.pem"
        private.write_bytes(key.private_bytes(ser.Encoding.PEM, ser.PrivateFormat.PKCS8, ser.NoEncryption()))
        public.write_bytes(key.public_key().public_bytes(ser.Encoding.PEM, ser.PublicFormat.SubjectPublicKeyInfo))
        node = self.node / "signed"
        store = Store(node / "boot")
        self.elf.write_bytes(kernel(1))
        Index(store).initialize(store.stage(self.files), signature.publisher(public))
        self.elf.write_bytes(kernel(2))
        bundle = self.node / "bundle"
        command("os-pack", dict(bundle=bundle, images=self.files, sign_key=private))
        request = dict(dir=node, bundle=bundle)
        self.assertEqual(command("os-stage", request)["version"], self.b)
        (bundle / (self.b + ".sig")).write_bytes(bytes(64))
        with self.assertRaisesRegex(ValueError, "signature"):
            command("os-stage", request)
        index = Index(store)
        index.read()
        index.arm(self.b, 1)
        (store.root / (self.b + ".sig")).unlink()
        self.assertEqual(index.select(), (self.a, None))


if __name__ == "__main__":
    unittest.main()
