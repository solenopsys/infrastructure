#!/usr/bin/env python3
"""Verify media, thumbnails, SQL index and seeking across a node restart."""
import hashlib,json,os,socket,subprocess,sys,tempfile
from pathlib import Path
from urllib.request import Request,urlopen
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'demos/smartworkshop'))
from verify import node

def port():
    sock=socket.socket();sock.bind(('127.0.0.1',0));n=sock.getsockname()[1];sock.close();return n

def check(profile,upload,data):
    p=port();proc=subprocess.Popen([sys.executable,str(ROOT/'demos/tube/tools/serve.py'),'--profile',str(profile),'--port',str(p)],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    try:
        if 'Tube UI:' not in proc.stdout.readline():raise RuntimeError('gateway startup failed')
        base=f'http://127.0.0.1:{p}'
        def req(path,method='GET',body=None,headers=None):
            if isinstance(body,dict):body=json.dumps(body).encode()
            with urlopen(Request(base+path,data=body,headers=headers or {},method=method),timeout=30) as response:
                return response.status,response.headers,response.read()
        def store(raw):
            size=max(4096,1<<(max(len(raw),1)-1).bit_length());block=raw.ljust(size,b'\0')
            status,_,body=req('/api/blocks','PUT',block);assert status==200
            address=json.loads(body)['hash'];assert address==hashlib.sha256(block).hexdigest();return address
        if upload:
            chunks=[data[i:i+1048576] for i in range(0,len(data),1048576)];refs=[{'hash':store(chunk),'bytes':len(chunk)} for chunk in chunks]
            thumb=store(b'thumbnail');meta={'schema':'tube/media-v1','mime':'video/mp4','size':len(data),'blocks':refs,'thumbnail':{'hash':thumb,'bytes':9,'mime':'image/jpeg'},'duration':3}
            meta_hash=store(json.dumps(meta).encode());status,_,_=req('/api/items','POST',{'id':'media-test','title':'Example','meta':meta_hash,'created':'2026-01-01'});assert status==201
        _,_,body=req('/api/items');feed=json.loads(body);assert feed['total']==1 and feed['items'][0]['title']=='Example'
        _,_,thumb=req('/api/thumb/media-test');assert thumb==b'thumbnail'
        start,end=1048571,1048593;status,headers,body=req('/api/media/media-test',headers={'Range':f'bytes={start}-{end}'})
        assert status==206 and body==data[start:end+1] and headers['Content-Range']==f'bytes {start}-{end}/{len(data)}'
        print('PASS:', 'uploaded and ranged' if upload else 'ranged after restart',flush=True)
    finally:proc.terminate();proc.wait(timeout=10)

if __name__=='__main__':
    data=os.urandom(1100000)
    with tempfile.TemporaryDirectory(prefix='converged-tube-node-') as tmp:
        state=Path(tmp);profile_path=state/'profile.json'
        with node(state) as p:
            profile_path.write_text(json.dumps(p));subprocess.run([sys.executable,str(ROOT/'demos/tube/tools/install.py'),'--profile',str(profile_path)],check=True);check(profile_path,True,data)
        with node(state) as p:
            profile_path.write_text(json.dumps(p));check(profile_path,False,data)
