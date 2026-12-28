#!/usr/bin/env python3
"""Publish the Files service and static assets to an existing Detonation cluster."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'demos/datasheets/tools'))
from blocks import put, rpc, store_blob

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', type=Path, required=True)
    parser.add_argument('--replicas', type=int, default=1)
    args = parser.parse_args()
    profile = json.loads(args.profile.read_text())
    nodes = len(profile.get('nodes') or [profile])
    if not 1 <= args.replicas <= nodes: raise ValueError('invalid replica count')
    with tempfile.TemporaryDirectory(prefix='files-service-') as temp:
        js = Path(temp) / 'files.js'
        subprocess.run(['bun',str(ROOT/'lang/transplit/bun-z-build.mjs'),str(ROOT/'demos/files/service/files.sz'),'--target','browser','--outfile',str(js)],check=True)
        bytecode = subprocess.check_output([str(ROOT/'lang/Z/.zig-cache/host/zrun-compile'),str(js)])
        if not bytecode.startswith(b'ZRUNBC01') or len(bytecode) > 4096: raise ValueError('invalid service bytecode')
        digest, = put(profile,[bytecode.ljust(4096,b'\0')],args.replicas,{})
        rpc(profile,[('config','set',['/services/files',{'hash':digest,'length':len(bytecode)}])])
        result, = rpc(profile,[('files','migrate',[])])
        if isinstance(result,dict) and 'error' in result: raise RuntimeError(result['error'])
        assets={}
        for name,mime in [('index.html','text/html; charset=utf-8'),('main.js','application/javascript; charset=utf-8'),('styles.css','text/css; charset=utf-8'),('transfer.worker.js','application/javascript; charset=utf-8'),('converged-core.wasm','application/wasm')]:
            raw=(ROOT/'demos/files/web/dist'/name).read_bytes()
            assets[name]={'mime':mime,**store_blob(profile,raw,args.replicas,{})}
        rpc(profile,[('config','set',['/apps/files/spa',assets])])
        print('Files service and SPA installed',flush=True)
if __name__ == '__main__': main()
