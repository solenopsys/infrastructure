import hashlib
from http.server import ThreadingHTTPServer
import importlib.util
import json
from pathlib import Path
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import zlib

root=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('files_gateway',root/'tools/serve.py')
gateway=importlib.util.module_from_spec(spec);spec.loader.exec_module(gateway)

class FakeClient:
    def __init__(self): self.blocks={};self.entries={}
    def put(self,block):
        digest=hashlib.sha256(block).hexdigest();self.blocks[digest]=block;return digest
    def get(self,hashes): return [self.blocks[h] for h in hashes]
    def entry(self,id): return self.entries.get(id)
    def parent(self,id):
        if id=='root':return
        if id not in self.entries or self.entries[id]['kind']!='folder':raise ValueError('folder not found')
    def rpc(self,calls):
        result=[]
        for _,method,args in calls:
            if method=='create':
                row=args[0]; self.entries[row[0]]=dict(zip(['id','parent','name','kind','meta','size','mime','created'],row));result.append(1)
            elif method=='count': result.append(sum(row['parent']==args[0] for row in self.entries.values()))
            elif method=='list': result.append([row for row in self.entries.values() if row['parent']==args[0]][args[2]:args[2]+args[1]])
            elif method=='delete': result.append(int(self.entries.pop(args[0],None) is not None))
        return result

class GatewayTest(unittest.TestCase):
    def setUp(self):
        self.client=FakeClient();self.server=ThreadingHTTPServer(('127.0.0.1',0),gateway.handler(self.client));self.thread=threading.Thread(target=self.server.serve_forever,daemon=True);self.thread.start();self.url='http://127.0.0.1:'+str(self.server.server_port)
    def tearDown(self): self.server.shutdown();self.server.server_close();self.thread.join()
    def request(self,path,method='GET',data=None):
        if isinstance(data,dict): data=json.dumps(data).encode()
        try:
            with urlopen(Request(self.url+path,data=data,method=method),timeout=4) as res: return res.status,json.loads(res.read())
        except HTTPError as error:
            with error: return error.code,json.loads(error.read())
    def block(self,data):
        padded=data.ljust(max(4096,1<<(max(len(data),1)-1).bit_length()),b'\0')
        status,result=self.request('/api/blocks','PUT',padded);self.assertEqual(status,200);return result['hash']
    def create(self,id,parent,name,kind,meta):
        ref=self.block(json.dumps(meta).encode());return self.request('/api/entries','POST',dict(id=id,parent=parent,name=name,kind=kind,meta=ref,created='2026-01-01'))
    def test_file_and_folder_metadata_and_shared_blocks(self):
        status,_=self.create('folder','root','docs','folder',dict(schema='files/folder-v1',name='docs'));self.assertEqual(status,201)
        raw=b'same bytes'*100; compressed=zlib.compress(raw); digest=self.block(compressed)
        for id in ('one','two'):
            meta=dict(schema='files/file-v1',name=id,mime='text/plain',size=len(raw),codec='deflate',compressed_size=len(compressed),blocks=[dict(hash=digest,bytes=len(compressed))])
            self.assertEqual(self.create(id,'folder',id,'file',meta)[0],201)
        self.assertEqual(self.request('/api/entries/folder','DELETE')[0],400)
        self.assertEqual(self.request('/api/entries/one','DELETE')[0],200)
        self.assertIn(digest,self.client.blocks)
        self.assertEqual(zlib.decompress(self.client.blocks[digest][:len(compressed)]),raw)
        status,rows=self.request('/api/entries?parent=folder');self.assertEqual((status,rows['total']),(200,1))
    def test_rejects_missing_block_invalid_names_and_invalid_sizes(self):
        self.assertEqual(self.request('/api/blocks','PUT',b'x'*100)[0],400)
        m=dict(schema='files/file-v1',name='bad',mime='text/plain',size=3,codec='deflate',compressed_size=2,blocks=[dict(hash='0'*64,bytes=2)])
        self.assertNotEqual(self.create('bad','root','bad','file',m)[0],201)
        self.assertNotIn('bad',self.client.entries)
        m=dict(schema='files/folder-v1',name='../evil')
        self.assertEqual(self.create('evil','root','../evil','folder',m)[0],400)

if __name__=='__main__':unittest.main()
