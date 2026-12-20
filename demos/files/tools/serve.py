#!/usr/bin/env python3
"""Serve the Files SPA and proxy content-addressed blocks to Detonation."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import sys
import threading
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT/'demos/datasheets/tools'))
from blocks import get, put, read_blob, rpc

HASH = re.compile(r'^[0-9a-f]{64}$')
ID = re.compile(r'^[a-zA-Z0-9_-]{1,80}$')
LIMIT = 1024*1024

class Client:
    def __init__(self, profile, replicas): self.profile=profile; self.replicas=replicas; self.lock=threading.RLock()
    def rpc(self, calls):
        with self.lock: return rpc(self.profile,calls)
    def get(self, hashes):
        with self.lock: return list(get(self.profile,hashes))
    def put(self, block):
        with self.lock: return put(self.profile,[block],self.replicas,{})[0]
    def asset(self, name):
        manifest, = self.rpc([('config','get',['/apps/files/spa'])])
        item = manifest[name]
        with self.lock: return item['mime'],read_blob(self.profile,item)
    def entry(self, id): return self.rpc([('files','get',[id])])[0]
    def parent(self, id):
        if id == 'root': return
        if not ID.fullmatch(id): raise ValueError('invalid parent')
        row=self.entry(id)
        if not row or row.get('kind') != 'folder': raise ValueError('folder not found')

def metadata(client, digest):
    if not HASH.fullmatch(digest): raise ValueError('invalid metadata address')
    block, = client.get([digest])
    obj=json.loads(block.rstrip(b'\0'))
    if not isinstance(obj,dict) or obj.get('schema') not in ('files/file-v1','files/folder-v1'): raise ValueError('invalid metadata')
    return obj

def handler(client):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, format, *args): pass
        def reply(self, value, status=200, mime='application/json; charset=utf-8'):
            body=value if isinstance(value,bytes) else json.dumps(value,ensure_ascii=False).encode()
            self.send_response(status); self.send_header('Content-Type',mime); self.send_header('Content-Length',str(len(body))); self.send_header('Cache-Control','no-store'); self.end_headers(); self.wfile.write(body)
        def body(self, limit):
            n=int(self.headers.get('Content-Length','0'))
            if n <= 0 or n > limit: raise ValueError('invalid request length')
            data=self.rfile.read(n)
            if len(data) != n: raise ValueError('incomplete body')
            return data
        def error_reply(self, error):
            self.reply({'error':str(error)},400 if isinstance(error,(ValueError,KeyError,TypeError,json.JSONDecodeError)) else 500)
        def do_GET(self):
            url=urlparse(self.path); q=parse_qs(url.query)
            try:
                if url.path == '/api/entries':
                    parent=q.get('parent',['root'])[0]; client.parent(parent)
                    limit=min(100,max(1,int(q.get('limit',['30'])[0]))); offset=max(0,int(q.get('offset',['0'])[0]))
                    rows,total=client.rpc([('files','list',[parent,limit,offset]),('files','count',[parent,limit,offset])])
                    self.reply({'items':rows,'total':total}); return
                if url.path.startswith('/api/metadata/'):
                    digest=url.path.removeprefix('/api/metadata/'); self.reply(metadata(client,digest)); return
                if url.path.startswith('/api/blocks/'):
                    digest=url.path.removeprefix('/api/blocks/')
                    if not HASH.fullmatch(digest): raise ValueError('invalid block hash')
                    block,=client.get([digest]); self.reply(block,mime='application/octet-stream'); return
                assets={'/':'index.html','/index.html':'index.html','/main.js':'main.js','/styles.css':'styles.css','/transfer.worker.js':'transfer.worker.js','/converged-core.wasm':'converged-core.wasm'}
                if url.path in assets:
                    mime,data=client.asset(assets[url.path]); self.reply(data,mime=mime); return
                self.reply({'error':'not_found'},404)
            except Exception as error: self.error_reply(error)
        def do_PUT(self):
            try:
                if urlparse(self.path).path != '/api/blocks': self.reply({'error':'not_found'},404); return
                block=self.body(LIMIT)
                if len(block)<4096 or len(block)&(len(block)-1): raise ValueError('block must be a Buddy size between 4 KiB and 1 MiB')
                digest=client.put(block)
                if digest != hashlib.sha256(block).hexdigest(): raise ValueError('block address mismatch')
                self.reply({'hash':digest})
            except Exception as error: self.error_reply(error)
        def do_POST(self):
            try:
                if urlparse(self.path).path != '/api/entries': self.reply({'error':'not_found'},404); return
                entry=json.loads(self.body(8192)); id=entry['id']; parent=entry['parent']; name=entry['name']; kind=entry['kind']; digest=entry['meta']
                if not isinstance(id,str) or not ID.fullmatch(id) or id == 'root': raise ValueError('invalid entry ID')
                if not isinstance(parent,str) or not isinstance(name,str) or not name or len(name.encode())>255 or name in ('.','..') or any(c in name for c in ('/','\\','\0')): raise ValueError('invalid name')
                if kind not in ('file','folder') or not isinstance(digest,str): raise ValueError('invalid entry')
                client.parent(parent); obj=metadata(client,digest)
                if obj.get('schema') != ('files/file-v1' if kind == 'file' else 'files/folder-v1') or obj.get('name') != name: raise ValueError('metadata mismatch')
                size=0; mime=''
                if kind == 'file':
                    size=obj.get('size'); mime=obj.get('mime'); chunks=obj.get('blocks'); compressed=obj.get('compressed_size')
                    if not isinstance(size,int) or isinstance(size,bool) or size < 0 or not isinstance(mime,str) or len(mime.encode())>255 or obj.get('codec') != 'deflate' or not isinstance(chunks,list) or not chunks or not isinstance(compressed,int): raise ValueError('invalid file metadata')
                    total=0
                    for item in chunks:
                        h=item.get('hash'); n=item.get('bytes')
                        if not isinstance(h,str) or not HASH.fullmatch(h) or not isinstance(n,int) or isinstance(n,bool) or n<1 or n>LIMIT: raise ValueError('invalid block reference')
                        total+=n
                    if total != compressed: raise ValueError('compressed size mismatch')
                    for i in range(0,len(chunks),8):
                        for block,item in zip(client.get([x['hash'] for x in chunks[i:i+8]]),chunks[i:i+8],strict=True):
                            if item['bytes']>len(block) or any(block[item['bytes']:]): raise ValueError('invalid padding')
                created=entry.get('created','')
                if not isinstance(created,str) or len(created)>40: raise ValueError('invalid timestamp')
                row=[id,parent,name,kind,digest,str(size),mime,created]
                result,=client.rpc([('files','create',[row])])
                if isinstance(result,dict) and 'error' in result: raise ValueError(result['error'])
                self.reply({'id':id,'meta':digest},201)
            except Exception as error: self.error_reply(error)
        def do_DELETE(self):
            try:
                path=urlparse(self.path).path
                if not path.startswith('/api/entries/'): self.reply({'error':'not_found'},404); return
                id=path.removeprefix('/api/entries/')
                if not ID.fullmatch(id) or id=='root': raise ValueError('invalid ID')
                row=client.entry(id)
                if not row: self.reply({'error':'not_found'},404); return
                if row['kind']=='folder':
                    count,=client.rpc([('files','count',[id,1,0])])
                    if count: raise ValueError('folder is not empty')
                result,=client.rpc([('files','delete',[id])]); self.reply({'deleted':result})
            except Exception as error: self.error_reply(error)
    return Handler

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile',type=Path,required=True);parser.add_argument('--port',type=int,default=8083);parser.add_argument('--replicas',type=int,default=1)
    args=parser.parse_args();profile=json.loads(args.profile.read_text());client=Client(profile,args.replicas)
    server=ThreadingHTTPServer(('127.0.0.1',args.port),handler(client))
    print(f'Files UI: http://127.0.0.1:{args.port}',flush=True)
    server.serve_forever()
if __name__ == '__main__': main()
