import hashlib
from http.server import ThreadingHTTPServer
import importlib.util
import json
from pathlib import Path
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import Request,urlopen

root=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('tube_gateway',root/'tools/serve.py');gateway=importlib.util.module_from_spec(spec);spec.loader.exec_module(gateway)
class FakeClient:
    def __init__(self):self.blocks={};self.rows={};self.reads=[]
    def put(self,block):
        digest=hashlib.sha256(block).hexdigest();self.blocks[digest]=block;return digest
    def get(self,hashes):self.reads.extend(hashes);return [self.blocks[h] for h in hashes]
    def item(self,id):return self.rows.get(id)
    def rpc(self,calls):
        result=[]
        for _,method,args in calls:
            if method=='create':
                row=args[0];self.rows[row[0]]=dict(zip(['id','title','kind','mime','size','meta','thumbnail','created'],row));result.append(1)
            elif method=='list':result.append(list(self.rows.values())[args[1]:args[1]+args[0]])
            elif method=='count':result.append(len(self.rows))
        return result
class GatewayTest(unittest.TestCase):
    def setUp(self):
        self.client=FakeClient();self.server=ThreadingHTTPServer(('127.0.0.1',0),gateway.handler(self.client));self.thread=threading.Thread(target=self.server.serve_forever,daemon=True);self.thread.start();self.base='http://127.0.0.1:'+str(self.server.server_port)
    def tearDown(self):self.server.shutdown();self.server.server_close();self.thread.join()
    def request(self,path,method='GET',data=None,headers=None):
        if isinstance(data,dict):data=json.dumps(data).encode()
        try:
            with urlopen(Request(self.base+path,data=data,headers=headers or {},method=method),timeout=5) as res:return res.status,dict(res.headers),res.read()
        except HTTPError as e:
            with e:return e.code,dict(e.headers),e.read()
    def block(self,data):
        block=data.ljust(max(4096,1<<(max(1,len(data))-1).bit_length()),b'\0')
        status,_,body=self.request('/api/blocks','PUT',block);self.assertEqual(status,200);return json.loads(body)['hash']
    def make_post(self):
        data=b'A'*gateway.LIMIT+b'0123456789';chunks=[data[:gateway.LIMIT],data[gateway.LIMIT:]];refs=[{'hash':self.block(c),'bytes':len(c)} for c in chunks]
        thumb=self.block(b'jpeg-test');meta={'schema':'tube/media-v1','mime':'video/mp4','size':len(data),'blocks':refs,'thumbnail':{'hash':thumb,'bytes':9,'mime':'image/jpeg'},'duration':None}
        meta_hash=self.block(json.dumps(meta).encode());status,_,_=self.request('/api/items','POST',{'id':'sample','title':'Sample','created':'2026-01-01','meta':meta_hash});self.assertEqual(status,201)
        self.client.reads.clear();return data,meta_hash,refs
    def test_range_crossing_block_boundary_and_suffix(self):
        data,meta,refs=self.make_post();start=gateway.LIMIT-3;end=gateway.LIMIT+4
        status,headers,body=self.request('/api/media/sample',headers={'Range':f'bytes={start}-{end}'})
        self.assertEqual(status,206);self.assertEqual(body,data[start:end+1]);self.assertEqual(headers['Content-Range'],f'bytes {start}-{end}/{len(data)}')
        self.assertEqual(self.client.reads,[meta,refs[0]['hash'],refs[1]['hash']])
        self.client.reads.clear();status,_,body=self.request('/api/media/sample',headers={'Range':'bytes=-4'});self.assertEqual((status,body),(206,data[-4:]));self.assertEqual(self.client.reads,[meta,refs[1]['hash']])
    def test_invalid_range_and_thumbnail(self):
        data,_,_=self.make_post();status,headers,body=self.request('/api/media/sample',headers={'Range':f'bytes={len(data)}-'})
        self.assertEqual(status,416);self.assertEqual(headers['Content-Range'],f'bytes */{len(data)}');self.assertEqual(body,b'')
        self.assertEqual(self.request('/api/media/sample',headers={'Range':'bytes=1-2,4-5'})[0],416)
        status,headers,body=self.request('/api/thumb/sample');self.assertEqual((status,headers['Content-Type'],body),(200,'image/jpeg',b'jpeg-test'))
    def test_missing_block_is_not_indexed(self):
        thumb=self.block(b'jpeg');meta={'schema':'tube/media-v1','mime':'image/png','size':1,'blocks':[{'hash':'0'*64,'bytes':1}],'thumbnail':{'hash':thumb,'bytes':4,'mime':'image/jpeg'}}
        digest=self.block(json.dumps(meta).encode());self.assertNotEqual(self.request('/api/items','POST',{'id':'bad','title':'bad','meta':digest,'created':'2026'})[0],201);self.assertNotIn('bad',self.client.rows)
if __name__=='__main__':unittest.main()
