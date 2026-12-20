import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import import_cluster
import run_cluster

class WasmAssetTest(unittest.TestCase):
    def test_gateway_resolves_wasm_from_spa_manifest(self):
        client = run_cluster.DetonationNodeClient(1, {})
        client.call = lambda *args: {'wasm': {'mime':'application/wasm', 'blocks':['a']}}
        with patch.object(run_cluster, 'read_blob', return_value=b'wasm-bytes'):
            self.assertEqual(client.get_spa_asset('/converged-core.wasm'), ('application/wasm', b'wasm-bytes'))

    def test_import_registers_wasm_asset(self):
        recorded = []
        def upload(profile, raw, replicas, counts): return {'size':len(raw)}
        def rpc(profile, requests): recorded.extend(requests); return [{}]
        with TemporaryDirectory() as directory:
            demo = Path(directory)
            dist = demo / 'web' / 'dist'
            dist.mkdir(parents=True)
            for name in ('index.html', 'styles.css', 'main.js', 'converged-core.wasm'):
                (dist / name).write_bytes(b'test')
            with patch.object(import_cluster, 'DEMO_DIR', demo), patch.object(import_cluster, 'store_blob', side_effect=upload), patch.object(import_cluster, 'rpc', side_effect=rpc):
                import_cluster.upload_static_spa({}, {})
        manifest = recorded[0][2][1]
        self.assertIn('wasm', manifest)
        self.assertEqual(manifest['wasm']['mime'], 'application/wasm')

if __name__ == '__main__': unittest.main()
