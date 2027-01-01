#!/usr/bin/env python3
"""Integration check on an isolated persistent Revolution/Detonation KVM node."""
import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
from urllib.request import Request, urlopen
import zlib

ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'demos/smartworkshop'))
from verify import node

def free_port():
    sock=socket.socket();sock.bind(('127.0.0.1',0));port=sock.getsockname()[1];sock.close();return port

def check(profile_path, upload, raw):
    port=free_port()
    process=subprocess.Popen([sys.executable,str(ROOT/'demos/files/tools/serve.py'),'--profile',str(profile_path),'--port',str(port)],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    try:
        if 'Files UI:' not in process.stdout.readline(): raise RuntimeError('gateway failed to start')
        base=f'http://127.0.0.1:{port}'
        def request(path,method='GET',data=None):
            if isinstance(data,dict):data=json.dumps(data).encode()
            with urlopen(Request(base+path,data=data,method=method),timeout=30) as response:
                return response.read() if path.startswith('/api/blocks/') else json.load(response)
        def store(data):
            size=max(4096,1<<(max(len(data),1)-1).bit_length());block=data.ljust(size,b'\0')
            digest=request('/api/blocks','PUT',block)['hash'];assert digest==hashlib.sha256(block).hexdigest();return digest
        if upload:
            folder=store(json.dumps({'schema':'files/folder-v1','name':'docs'}).encode())
            request('/api/entries','POST',{'id':'folder1','parent':'root','name':'docs','kind':'folder','meta':folder,'created':'2026-01-01'})
            compressed=zlib.compress(raw);refs=[]
            for pos in range(0,len(compressed),1024*1024):
                chunk=compressed[pos:pos+1024*1024];refs.append({'hash':store(chunk),'bytes':len(chunk)})
            meta={'schema':'files/file-v1','name':'payload.bin','mime':'application/octet-stream','size':len(raw),'codec':'deflate','compressed_size':len(compressed),'blocks':refs}
            digest=store(json.dumps(meta).encode())
            request('/api/entries','POST',{'id':'file1','parent':'folder1','name':'payload.bin','kind':'file','meta':digest,'created':'2026-01-01'})
            meta['name']='copy.bin'
            copy_digest=store(json.dumps(meta).encode())
            request('/api/entries','POST',{'id':'file2','parent':'folder1','name':'copy.bin','kind':'file','meta':copy_digest,'created':'2026-01-01'})
            request('/api/entries/file1','DELETE')
        listing=request('/api/entries?parent=folder1');assert listing['total']==1,listing
        entry=listing['items'][0];meta=request('/api/metadata/'+entry['meta'])
        stream=b''.join(request('/api/blocks/'+ref['hash'])[:ref['bytes']] for ref in meta['blocks'])
        assert zlib.decompress(stream)==raw
        print('PASS:', 'uploaded and verified' if upload else 'verified after restart',flush=True)
    finally:
        process.terminate();process.wait(timeout=10)

if __name__=='__main__':
    raw=os.urandom(1100000)
    with tempfile.TemporaryDirectory(prefix='converged-files-node-') as tmp:
        state=Path(tmp)
        with node(state) as profile:
            profile_path=state/'profile.json';profile_path.write_text(json.dumps(profile))
            subprocess.run([sys.executable,str(ROOT/'demos/files/tools/install.py'),'--profile',str(profile_path)],check=True)
            check(profile_path,True,raw)
        with node(state) as profile:
            profile_path.write_text(json.dumps(profile));check(profile_path,False,raw)
