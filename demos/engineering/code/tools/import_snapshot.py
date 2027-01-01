#!/usr/bin/env python3
"""Publish a source snapshot and its commit metadata to a Detonation cluster."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'demos/datasheets/tools'))
from blocks import put, rpc  # noqa: E402
from importlib.util import spec_from_file_location, module_from_spec
spec = spec_from_file_location('code_blocks', Path(__file__).with_name('blocks.py'))
code_blocks = module_from_spec(spec); spec.loader.exec_module(code_blocks)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', type=Path, required=True)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--repository', required=True)
    parser.add_argument('--message', required=True)
    parser.add_argument('--author', default='')
    parser.add_argument('--parent', default='', help='Previous CODE commit hash')
    parser.add_argument('--replicas', type=int, default=1)
    args = parser.parse_args()
    if not args.repository or not args.message or any(len(v) > 512 for v in (args.repository, args.message, args.author)):
        raise ValueError('repository and message are required; fields must fit 512 bytes')
    if args.parent and (not args.parent.startswith('sha256:') or len(args.parent) != 71 or any(c not in '0123456789abcdef' for c in args.parent[7:])):
        raise ValueError('parent must be a CODE commit hash')
    profile = json.loads(args.profile.read_text())
    root = args.source.resolve()
    if not root.is_dir(): raise ValueError('source must be a directory')
    with tempfile.TemporaryDirectory(prefix='code-demo-') as directory:
        js = Path(directory) / 'code.js'
        subprocess.run(['bun', str(ROOT / 'lang/transplit/bun-z-build.mjs'), str(ROOT / 'demos/code/service/code.sz'), '--target', 'browser', '--outfile', str(js)], check=True)
        code = subprocess.check_output([str(ROOT / 'lang/Z/.zig-cache/host/zrun-compile'), str(js)])
        if not code.startswith(b'ZRUNBC01') or len(code) > 4096: raise ValueError('invalid service bytecode')
        digest, = put(profile, [code.ljust(4096, b'\0')], args.replicas, {})
        rpc(profile, [('config', 'set', ['/services/code', {'hash': digest, 'length': len(code)}])])
        result, = rpc(profile, [('code', 'migrate', [])])
        if isinstance(result, dict) and 'error' in result: raise RuntimeError(result['error'])
        def store(block):
            digest, = put(profile, [block], args.replicas, {})
            if 'sha256:' + digest != code_blocks.address(block): raise ValueError('unexpected address')
            return 'sha256:' + digest
        def tree(path):
            entries = []
            for child in sorted(path.iterdir(), key=lambda item: item.name.encode()):
                if child.name in ('.git', '.repo') or child.is_symlink(): continue
                if child.is_dir():
                    entries.append({'hash': tree(child), 'kind': 'dir', 'mode': '0755', 'name': child.name})
                elif child.is_file():
                    blocks, reference = code_blocks.file_blocks(child.read_bytes())
                    for block in blocks: store(block)
                    entries.append({'hash': reference, 'kind': 'file', 'mode': '0755' if os.access(child, os.X_OK) else '0644', 'name': child.name})
            return store(code_blocks.json_block({'entries':entries, 'type':'tree', 'v':1}))
        tree_hash = tree(root)
        timestamp = str(time.time_ns())
        commit = {'author':args.author, 'message':args.message, 'parent':args.parent, 'time_ns':timestamp, 'tree':tree_hash, 'type':'commit', 'status':'committed', 'v':1}
        commit_hash = store(code_blocks.json_block(commit))
        result, = rpc(profile, [('code', 'addCommit', [[commit_hash, args.repository, args.parent, tree_hash, args.author, args.message, timestamp]])])
        if isinstance(result, dict) and 'error' in result: raise RuntimeError(result['error'])
        print(commit_hash)

if __name__ == '__main__': main()
