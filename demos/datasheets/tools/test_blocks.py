import json
import unittest
from unittest.mock import patch

import blocks


class StorageTest(unittest.TestCase):
    def setUp(self):
        self.disk = {}
        self.methods = []
        mock = patch.object(blocks, "rpc", self.rpc)
        mock.start()
        self.addCleanup(mock.stop)

    def rpc(self, profile, requests):
        out = []
        for service, method, data in requests:
            self.assertEqual(service, "mosaic")
            self.assertIsInstance(data, bytes)
            self.methods.append(method)
            if method == "get_raw":
                out.append(self.disk[data.hex()])
            elif method == "put_raw":
                payload = data[1:]
                address = blocks.digest(payload)
                self.disk[address] = payload
                out.append(dict(hash=address, size=len(payload), replicas=data[0], nodes=[0]))
            elif method == "put_batch":
                n = data[0]
                pos = 1 + n
                hashes = []
                for cls in data[1:pos]:
                    size = 4096 << cls
                    payload = data[pos:pos+size]
                    self.assertEqual(len(payload), size)
                    pos += size
                    hashes.append(blocks.digest(payload))
                    self.disk[hashes[-1]] = payload
                self.assertEqual(pos, len(data))
                out.append(dict(hashes=hashes))
            else:
                self.fail(method)
        return out

    def store(self, raw, profile=None):
        sha = blocks.digest(raw)
        items, ref = blocks.prepare_pdf(raw, dict(pdf_size=len(raw), pdf_sha256=sha,
                                                pdf_zip_member="docs/тест.pdf"))
        blocks.publish(profile or {}, items, 1, {})
        return sha, ref

    def test_single_requires_metadata(self):
        data = b"%PDF" * 123
        sha, ref = self.store(data)
        self.assertEqual(self.methods, ["put_batch"])
        meta = json.loads(self.disk[ref["meta"]].rstrip(b"\0"))
        self.assertEqual((meta["filename"], meta["type"], meta["codec"]),
                         ("тест.pdf", "datasheet", "lz4"))
        self.assertEqual(blocks.read_pdf({}, sha, ref), data)
        del self.disk[ref["meta"]]
        with self.assertRaises(KeyError):
            blocks.read_pdf({}, sha, ref)

    def test_repeated_chunks_keep_order(self):
        data = b"X" * (blocks.CHUNK * 2) + b"end"
        sha, ref = self.store(data, {"nodes": [{}, {}, {}]})
        self.assertEqual(self.methods, ["put_raw"] * 3)
        self.assertEqual(blocks.read_pdf({}, sha, ref), data)
        with self.assertRaises(ValueError):
            blocks.read_pdf({}, "0" * 64, ref)
        self.disk[ref["meta"]] = bytes(4096)
        with self.assertRaises(ValueError):
            blocks.read_pdf({}, sha, ref)

    def test_malformed_lengths(self):
        for n, size in [(0, 1), (5, 1), (1, 2**32 - 1)]:
            with self.assertRaises(ValueError):
                blocks.decompress(blocks.HEADER.pack(n, size) + b"x")


if __name__ == "__main__":
    unittest.main()
