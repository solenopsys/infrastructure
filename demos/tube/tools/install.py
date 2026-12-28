#!/usr/bin/env python3
"""Publish Tube's zRun service and browser assets to a Detonation cluster."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'demos/datasheets/tools'))
from blocks import put,rpc,store_blob

def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--profile',type=Path,required=True);parser.add_argument('--replicas',type=int,default=1);args=parser.parse_args()
    profile=json.loads(args.profile.read_text());nodes=len(profile.get('nodes') or [profile])
    if not 1<=args.replicas<=nodes:raise ValueError('invalid replica count')
    with tempfile.TemporaryDirectory(prefix='tube-service-') as tmp:
        js=Path(tmp)/'tube.js'
        subprocess.run(['bun',str(ROOT/'lang/transplit/bun-z-build.mjs'),str(ROOT/'demos/tube/service/tube.sz'),'--target','browser','--outfile',str(js)],check=True)
        code=subprocess.check_output([str(ROOT/'lang/Z/.zig-cache/host/zrun-compile'),str(js)])
        if not code.startswith(b'ZRUNBC01') or len(code)>4096:raise ValueError('invalid service bytecode')
        digest,=put(profile,[code.ljust(4096,b'\0')],args.replicas,{})
        rpc(profile,[('config','set',['/services/tube',{'hash':digest,'length':len(code)}])])
        result,=rpc(profile,[('tube','migrate',[])])
        if isinstance(result,dict) and 'error' in result:raise RuntimeError(result['error'])
        assets={}
        for name,mime in [('index.html','text/html; charset=utf-8'),('main.js','application/javascript; charset=utf-8'),('styles.css','text/css; charset=utf-8'),('transfer.worker.js','application/javascript; charset=utf-8'),('converged-core.wasm','application/wasm')]:
            raw=(ROOT/'demos/tube/web/dist'/name).read_bytes();assets[name]={'mime':mime,**store_blob(profile,raw,args.replicas,{})}
        rpc(profile,[('config','set',['/apps/tube/spa',assets])]);print('Tube service and SPA installed',flush=True)
if __name__=='__main__':main()
