import {expect,test} from 'bun:test';
import {downloadFile,type DownloadProgress} from '../src/download';
import {BlockSplitter,hashBlock} from '../src/transfer';

async function fixture(raw:Uint8Array){
  const compressed=new Uint8Array(await new Response(new Blob([raw]).stream().pipeThrough(new CompressionStream('deflate'))).arrayBuffer());
  const blocks=new Map<string,Uint8Array>();const splitter=new BlockSplitter(async block=>{const hash=await hashBlock(block);blocks.set(hash,block.slice());return hash;});
  await splitter.push(compressed);await splitter.finish();
  return {blocks,meta:{schema:'files/file-v1',name:'test.bin',mime:'application/octet-stream',size:raw.length,codec:'deflate',compressed_size:compressed.length,blocks:splitter.blocks}};
}

test('download tracks actual blocks and closes the chosen file after verified bytes',async()=>{
  const raw=new Uint8Array(1200000);for(let i=0;i<raw.length;i+=65536)crypto.getRandomValues(raw.subarray(i,Math.min(i+65536,raw.length)));
  const data=await fixture(raw);const original=globalThis.fetch;const seen:DownloadProgress[]=[];const written:Uint8Array[]=[];let closed=false,aborted=false;
  globalThis.fetch=async input=>{const url=String(input);if(url.startsWith('/api/metadata/'))return Response.json(data.meta);const block=data.blocks.get(url.split('/').at(-1)!);return block?new Response(block):new Response('',{status:404});};
  try{
    const result=await downloadFile({name:'test.bin',meta:'abc'},{onProgress:p=>seen.push(p),handle:{async createWritable(){return {async write(chunk){written.push(chunk.slice());},async close(){closed=true;},async abort(){aborted=true;}};}}});
    expect(result.kind).toBe('saved');expect(closed).toBe(true);expect(aborted).toBe(false);
    expect(new Uint8Array(await new Blob(written).arrayBuffer())).toEqual(raw);
    expect(seen[0].stage).toBe('metadata');expect(seen.at(-1)?.stage).toBe('saving');
    expect(seen.at(-1)?.bytes).toBe(data.meta.compressed_size);expect(seen.at(-1)?.blocks).toBe(data.meta.blocks.length);
    expect(seen.filter(x=>x.stage==='downloading'&&x.blocks>0).length).toBe(data.meta.blocks.length);
  }finally{globalThis.fetch=original;}
});

test('failed block retrieval aborts the destination and does not report success',async()=>{
  const data=await fixture(new TextEncoder().encode('abc'));const original=globalThis.fetch;let closed=false,aborted=false;
  globalThis.fetch=async input=>String(input).startsWith('/api/metadata/')?Response.json(data.meta):new Response('',{status:500});
  try{
    await expect(downloadFile({name:'x',meta:'y'},{onProgress:()=>{},handle:{async createWritable(){return {async write(){},async close(){closed=true;},async abort(){aborted=true;}};}}})).rejects.toThrow('Cannot read block');
    expect(aborted).toBe(true);expect(closed).toBe(false);
  }finally{globalThis.fetch=original;}
});

test('empty file without a file picker returns a downloadable empty Blob',async()=>{
  const data=await fixture(new Uint8Array());const original=globalThis.fetch;
  globalThis.fetch=async input=>String(input).startsWith('/api/metadata/')?Response.json(data.meta):new Response(data.blocks.get(String(input).split('/').at(-1)!)!);
  try{const result=await downloadFile({name:'empty',meta:'y'},{onProgress:()=>{}});expect(result.kind).toBe('blob');if(result.kind==='blob')expect(result.blob.size).toBe(0);}
  finally{globalThis.fetch=original;}
});

test('an unavailable writable falls back to browser download',async()=>{
  const raw=new TextEncoder().encode('fallback');const data=await fixture(raw);const original=globalThis.fetch;
  globalThis.fetch=async input=>String(input).startsWith('/api/metadata/')?Response.json(data.meta):new Response(data.blocks.get(String(input).split('/').at(-1)!)!);
  try{
    const result=await downloadFile({name:'file',meta:'y'},{onProgress:()=>{},handle:{async createWritable(){throw new Error('No filesystem access');}}});
    expect(result.kind).toBe('blob');if(result.kind==='blob')expect(await result.blob.text()).toBe('fallback');
  }finally{globalThis.fetch=original;}
});

test('cancellation aborts the writable instead of reporting success',async()=>{
  const data=await fixture(new TextEncoder().encode('data'));const original=globalThis.fetch;const controller=new AbortController();let aborted=false;
  globalThis.fetch=async input=>String(input).startsWith('/api/metadata/')?Response.json(data.meta):new Response(data.blocks.get(String(input).split('/').at(-1)!)!);
  try{
    await expect(downloadFile({name:'file',meta:'y'},{signal:controller.signal,onProgress:p=>{if(p.blocks)controller.abort();},handle:{async createWritable(){return {async write(){},async close(){throw new Error('must not close');},async abort(){aborted=true;}};}}})).rejects.toHaveProperty('name','AbortError');
    expect(aborted).toBe(true);
  }finally{globalThis.fetch=original;}
});
