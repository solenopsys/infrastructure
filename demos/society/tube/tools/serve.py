#!/usr/bin/env python3
"""Tube HTTP gateway: SQL feed and media ranges backed by Mosaic blocks."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import sys
import threading
from urllib.parse import parse_qs, urlparse

ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'demos/datasheets/tools'))
from blocks import get,put,read_blob,rpc
HASH=re.compile(r'^[0-9a-f]{64}$');ID=re.compile(r'^[a-zA-Z0-9_-]{1,80}$');LIMIT=1024*1024
MIMES={'video/mp4':'video','video/webm':'video','image/jpeg':'image','image/png':'image','image/webp':'image','image/gif':'image'}

class Client:
    def __init__(self,profile,replicas):self.profile=profile;self.replicas=replicas;self.lock=threading.RLock()
    def rpc(self,calls):
        with self.lock:return rpc(self.profile,calls)
    def get(self,hashes):
        with self.lock:return list(get(self.profile,hashes))
    def put(self,block):
        with self.lock:return put(self.profile,[block],self.replicas,{})[0]
    def item(self,id):return self.rpc([('tube','get',[id])])[0]
    def asset(self,name):
        manifest,=self.rpc([('config','get',['/apps/tube/spa'])]);item=manifest[name]
        with self.lock:return item['mime'],read_blob(self.profile,item)

def read_meta(client,digest):
    if not isinstance(digest,str) or not HASH.fullmatch(digest):raise ValueError('invalid metadata hash')
    block,=client.get([digest]);meta=json.loads(block.rstrip(b'\0'))
    if not isinstance(meta,dict) or meta.get('schema')!='tube/media-v1':raise ValueError('invalid media metadata')
    mime=meta.get('mime');size=meta.get('size');blocks=meta.get('blocks');thumbnail=meta.get('thumbnail')
    if mime not in MIMES or not isinstance(size,int) or isinstance(size,bool) or size<=0 or not isinstance(blocks,list) or not blocks or not isinstance(thumbnail,dict):raise ValueError('invalid media metadata')
    if not isinstance(thumbnail.get('hash'),str) or not HASH.fullmatch(thumbnail['hash']) or not isinstance(thumbnail.get('bytes'),int) or isinstance(thumbnail['bytes'],bool) or not 0<thumbnail['bytes']<=LIMIT or thumbnail.get('mime')!='image/jpeg':raise ValueError('invalid thumbnail')
    total=0
    for i,ref in enumerate(blocks):
        if not isinstance(ref,dict) or not isinstance(ref.get('hash'),str) or not HASH.fullmatch(ref['hash']) or not isinstance(ref.get('bytes'),int) or isinstance(ref['bytes'],bool) or not 0<ref['bytes']<=LIMIT:raise ValueError('invalid media block')
        if i<len(blocks)-1 and ref['bytes']!=LIMIT:raise ValueError('invalid media block layout')
        total+=ref['bytes']
    if total!=size:raise ValueError('invalid media size')
    return meta

def parse_range(value,size):
    """Return inclusive range; None means whole object; reject multi-ranges."""
    if not value:return None
    match=re.fullmatch(r'bytes=(\d*)-(\d*)',value.strip())
    if not match or not (match.group(1) or match.group(2)) or size<=0:raise ValueError('invalid range')
    start,end=match.groups()
    if not start:
        count=int(end)
        if count==0:raise ValueError('invalid range')
        return max(0,size-count),size-1
    first=int(start)
    if first>=size:raise ValueError('range out of bounds')
    last=min(int(end),size-1) if end else size-1
    if last<first:raise ValueError('invalid range')
    return first,last

def handler(client):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,fmt,*args):pass
        def reply(self,value,status=200,mime='application/json; charset=utf-8'):
            body=value if isinstance(value,bytes) else json.dumps(value,ensure_ascii=False).encode()
            self.send_response(status);self.send_header('Content-Type',mime);self.send_header('Content-Length',str(len(body)));self.send_header('Cache-Control','no-store');self.send_header('X-Content-Type-Options','nosniff');self.end_headers();self.wfile.write(body)
        def body(self,limit):
            size=int(self.headers.get('Content-Length','0'))
            if size<=0 or size>limit:raise ValueError('invalid request length')
            data=self.rfile.read(size)
            if len(data)!=size:raise ValueError('incomplete body')
            return data
        def error_reply(self,error):self.reply({'error':str(error)},400 if isinstance(error,(ValueError,KeyError,TypeError)) else 500)
        def media(self,id,thumbnail=False):
            if not ID.fullmatch(id):raise ValueError('invalid ID')
            row=client.item(id)
            if not row:self.reply({'error':'not_found'},404);return
            meta=read_meta(client,row['meta'])
            if row['mime']!=meta['mime'] or row['size']!=str(meta['size']) or row['thumbnail']!=meta['thumbnail']['hash']:raise ValueError('index metadata mismatch')
            if thumbnail:
                ref=meta['thumbnail'];block,=client.get([ref['hash']]);n=ref['bytes']
                if n>len(block) or any(block[n:]):raise ValueError('invalid thumbnail padding')
                self.reply(block[:n],mime='image/jpeg');return
            size=meta['size']
            try:parsed=parse_range(self.headers.get('Range'),size)
            except ValueError:
                self.send_response(416);self.send_header('Content-Range',f'bytes */{size}');self.send_header('Content-Length','0');self.end_headers();return
            first,last=parsed or (0,size-1)
            first_index=first//LIMIT;last_index=last//LIMIT
            # Validate the first block before sending HTTP headers.
            ref=meta['blocks'][first_index];initial,=client.get([ref['hash']])
            if len(initial)<ref['bytes'] or any(initial[ref['bytes']:]):raise ValueError('invalid block padding')
            self.send_response(206 if parsed else 200);self.send_header('Content-Type',meta['mime']);self.send_header('Accept-Ranges','bytes');self.send_header('Content-Length',str(last-first+1));self.send_header('X-Content-Type-Options','nosniff')
            if parsed:self.send_header('Content-Range',f'bytes {first}-{last}/{size}')
            self.end_headers()
            try:
                for index in range(first_index,last_index+1):
                    ref=meta['blocks'][index];block=initial if index==first_index else client.get([ref['hash']])[0]
                    if len(block)<ref['bytes'] or any(block[ref['bytes']:]):self.close_connection=True;return
                    start=max(0,first-index*LIMIT);end=min(ref['bytes'],last-index*LIMIT+1)
                    self.wfile.write(block[start:end])
            except (BrokenPipeError,ConnectionResetError):self.close_connection=True
            except Exception:self.close_connection=True
        def do_GET(self):
            url=urlparse(self.path);q=parse_qs(url.query)
            try:
                if url.path=='/api/items':
                    limit=min(100,max(1,int(q.get('limit',['30'])[0])));offset=max(0,int(q.get('offset',['0'])[0]))
                    rows,total=client.rpc([('tube','list',[limit,offset]),('tube','count',[limit,offset])]);self.reply({'items':rows,'total':total});return
                if url.path.startswith('/api/media/'):self.media(url.path.removeprefix('/api/media/'));return
                if url.path.startswith('/api/thumb/'):self.media(url.path.removeprefix('/api/thumb/'),True);return
                assets={'/':'index.html','/index.html':'index.html','/main.js':'main.js','/styles.css':'styles.css','/transfer.worker.js':'transfer.worker.js','/converged-core.wasm':'converged-core.wasm'}
                if url.path in assets:
                    mime,data=client.asset(assets[url.path]);self.reply(data,mime=mime);return
                self.reply({'error':'not_found'},404)
            except (BrokenPipeError,ConnectionResetError):self.close_connection=True
            except Exception as error:self.error_reply(error)
        def do_PUT(self):
            try:
                if urlparse(self.path).path!='/api/blocks':self.reply({'error':'not_found'},404);return
                block=self.body(LIMIT)
                if len(block)<4096 or len(block)&(len(block)-1):raise ValueError('invalid Buddy block size')
                digest=client.put(block)
                if digest!=hashlib.sha256(block).hexdigest():raise ValueError('block address mismatch')
                self.reply({'hash':digest})
            except Exception as error:self.error_reply(error)
        def do_POST(self):
            try:
                if urlparse(self.path).path!='/api/items':self.reply({'error':'not_found'},404);return
                obj=json.loads(self.body(8192));id=obj['id'];title=obj['title'];digest=obj['meta'];created=obj['created']
                if not isinstance(id,str) or not ID.fullmatch(id) or not isinstance(title,str) or not title.strip() or len(title.encode())>480 or not isinstance(created,str) or len(created)>40:raise ValueError('invalid post')
                meta=read_meta(client,digest)
                refs=meta['blocks']+[meta['thumbnail']]
                # A post becomes visible only after all referenced blocks are readable.
                for pos in range(0,len(refs),8):
                    group=refs[pos:pos+8]
                    for block,ref in zip(client.get([x['hash'] for x in group]),group,strict=True):
                        if len(block)<ref['bytes'] or any(block[ref['bytes']:]):raise ValueError('invalid block padding')
                row=[id,title.strip(),MIMES[meta['mime']],meta['mime'],str(meta['size']),digest,meta['thumbnail']['hash'],created]
                result,=client.rpc([('tube','create',[row])])
                if isinstance(result,dict) and 'error' in result:raise ValueError(result['error'])
                self.reply({'id':id},201)
            except Exception as error:self.error_reply(error)
    return Handler

def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--profile',type=Path,required=True);parser.add_argument('--port',type=int,default=8084);parser.add_argument('--replicas',type=int,default=1);args=parser.parse_args()
    profile=json.loads(args.profile.read_text());server=ThreadingHTTPServer(('127.0.0.1',args.port),handler(Client(profile,args.replicas)))
    print(f'Tube UI: http://127.0.0.1:{args.port}',flush=True);server.serve_forever()
if __name__=='__main__':main()
