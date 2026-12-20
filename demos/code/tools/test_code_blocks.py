import hashlib
import json
import unittest
from blocks import address, file_blocks, json_block, padded

class BlocksTest(unittest.TestCase):
    def test_file_chunks_and_manifest(self):
        raw = b'a' * (1024 * 1024 + 13)
        blocks, ref = file_blocks(raw)
        meta = json.loads(blocks[-1].rstrip(b'\0'))
        self.assertEqual(ref, address(blocks[-1]))
        self.assertEqual(meta['digest'], 'sha256:' + hashlib.sha256(raw).hexdigest())
        self.assertEqual(sum(item['bytes'] for item in meta['chunks']), len(raw))
        self.assertEqual(b''.join(block[:item['bytes']] for block, item in zip(blocks, meta['chunks'])), raw)
        for block, item in zip(blocks, meta['chunks']):
            self.assertEqual(address(block), item['hash'])

    def test_empty_file(self):
        blocks, _ = file_blocks(b'')
        self.assertEqual(len(blocks[0]), 4096)
        self.assertEqual(json.loads(blocks[-1].rstrip(b'\0'))['chunks'][0]['bytes'], 0)

    def test_padded_json(self):
        block = json_block({'type':'tree', 'entries':[]})
        self.assertEqual(len(block), 4096)
        self.assertEqual(json.loads(block.rstrip(b'\0'))['type'], 'tree')
        self.assertRaises(ValueError, padded, b'x' * (1024 * 1024 + 1))

if __name__ == '__main__': unittest.main()
