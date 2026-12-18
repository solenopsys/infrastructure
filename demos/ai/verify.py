"""Integration tests. Reference ONNX Runtime is used only by this host process."""

import http.client
import itertools
import json
import tempfile
import threading
import unittest
from pathlib import Path

import numpy as np
import onnxruntime as ort

from blocks import HERE, SOURCE, STORE, assemble, compress_weights
from guest import TIMEOUT, boot
from serve import server


class Reference:
    def __init__(self):
        opts = ort.SessionOptions()
        opts.intra_op_num_threads = 2
        self.session = ort.InferenceSession(
            str(SOURCE / "granite97.onnx"), opts, providers=["CPUExecutionProvider"]
        )
        model = json.loads((SOURCE / "tokenizer.json").read_bytes())["model"]
        self.vocab = model["vocab"]
        self.ranks = {tuple(pair): i for i, pair in enumerate(model["merges"])}

    def embed(self, text):
        # Independent implementation of the original Zig BPE using strings.
        plain = [*range(33, 127), *range(161, 173), *range(174, 256)]
        escaped = [b for b in range(256) if b not in plain]
        pieces = [
            chr(b if b in plain else 256 + escaped.index(b)) for b in text.encode()
        ]
        while len(pieces) > 1:
            rank, pos = min(
                (self.ranks.get(pair, 10**9), i)
                for i, pair in enumerate(itertools.pairwise(pieces))
            )
            if rank == 10**9:
                break
            pieces[pos : pos + 2] = ["".join(pieces[pos : pos + 2])]
        ids = np.array(
            [[179934, *[self.vocab[p] for p in pieces[:510]], 179938]], dtype=np.int64
        )
        output = self.session.run(
            ["last_hidden"], {"input_ids": ids, "attention_mask": np.ones_like(ids)}
        )
        first = output[0][0, 0]
        return ids.size, first / np.linalg.norm(first)


class CaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.reference = Reference()
        guest = cls.enterClassContext(boot())
        cls.http = cls.enterClassContext(server(guest))
        thread = threading.Thread(target=cls.http.serve_forever, daemon=True)
        thread.start()
        cls.addClassCleanup(cls.http.shutdown)

    def request(self, path, data=None, status=200):
        conn = http.client.HTTPConnection(
            "127.0.0.1", self.http.server_port, timeout=TIMEOUT + 5
        )
        try:
            conn.request(
                "GET" if data is None else "POST",
                path,
                json.dumps(data, ensure_ascii=False).encode()
                if data is not None
                else None,
            )
            response = conn.getresponse()
            body = json.loads(response.read())
            self.assertEqual(response.status, status, body)
            return body
        finally:
            conn.close()

    def test_max_length(self):
        self.check_vectors(["заказ 42! " * 150])

    def test_vectors(self):
        self.check_vectors(
            [
                "открой список заказов",
                "show me order 4815",
                "zeige die Geräte",
                "abre la conversación",
                "affiche les commandes",
                "apri la chat",
                "abra os clientes",
                "а",
                "  a\t  test\n",
                "新しい注文",
            ]
        )

    def check_vectors(self, texts):
        worst = 0
        for text in texts:
            with self.subTest(text=text[:40]):
                actual = self.request("/embed", {"text": text})
                n, expected = self.reference.embed(text)
                self.assertEqual(actual["tokens"], n)
                if len(text) > 1000:
                    self.assertEqual(n, 512)
                vector = np.asarray(actual["vector"])
                self.assertEqual(vector.shape, (384,))
                err = np.max(np.abs(expected - vector))
                worst = max(err, worst)
                self.assertLess(err, 1e-5)
                self.assertGreater(vector @ expected, 0.99999)
        print(f"Maximum guest/ORT component error: {worst:.3g}")

    def test_routing(self):
        self.assertTrue(self.request("/healthz")["ok"])
        doc = json.loads((HERE / "example.json").read_bytes())
        self.assertEqual(self.request("/contexts", doc)["vectors"], 4)
        self.request("/contexts", doc, 409)
        for text, command in [
            ("покажи заказы", "orders"),
            ("открой клиентов", "clients"),
            ("открой список заказов", "orders"),
            ("open customers", "clients"),
            ("what is the weather?", None),
        ]:
            result = self.request("/route", {"context": "workshop", "text": text})
            self.assertEqual(result["command"], command, result)
            self.assertEqual(result["decision"], "EXECUTE" if command else "UNKNOWN")
            if text == "открой список заказов":
                self.assertAlmostEqual(result["score"], 0.8679, places=4)
        self.request("/contexts", {"key": "empty", "sections": []})
        result = self.request("/route", {"context": "empty", "text": "покажи заказы"})
        self.assertEqual(result["reason"], "no_examples")
        self.request("/route", {"context": "absent", "text": "hello"}, 404)

    def test_recovery(self):
        self.request("/embed", {"text": "a" * 4097}, 400)
        self.request("/embed", {"text": "\0"}, 400)
        self.assertTrue(self.request("/healthz")["ok"])
        doc = json.loads((HERE / "example.json").read_bytes())
        doc["key"] = "rollback"
        doc["sections"][0]["commands"][0]["examples"] = {"ru": ["one", "\0"]}
        self.request("/contexts", doc, 400)
        self.request("/contexts", {"key": "rollback", "sections": []})

    def test_weight_stream(self):
        import zstandard

        # Enough incompressible bytes to cross a Buddy block boundary.
        raw = np.random.default_rng(42).bytes((1 << 20) + 4096)
        frame = compress_weights(raw)
        self.assertGreater(len(frame), 1 << 20)
        decoded = zstandard.ZstdDecompressor().decompress(frame, allow_extra_data=False)
        lanes = np.frombuffer(decoded, dtype=np.uint8).reshape(4, -1)
        self.assertEqual(lanes.T.tobytes(), raw)

    def test_corrupt(self):
        with tempfile.TemporaryDirectory() as temp:
            store = Path(temp)
            (store / "blocks").mkdir()
            key = (STORE / "root").read_text().strip()
            (store / "root").write_text(key)
            root = bytearray((STORE / "blocks" / key).read_bytes())
            root[-1] ^= 1
            (store / "blocks" / key).write_bytes(root)
            with self.assertRaisesRegex(ValueError, "Corrupt block"):
                assemble(store, store / "image")


if __name__ == "__main__":
    unittest.main(verbosity=2)
