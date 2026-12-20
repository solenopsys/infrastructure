import {expect,test} from 'bun:test';
import {BlockSplitter,MAX_BLOCK,MIN_BLOCK,hashBlock,pad} from '../src/transfer';

test('splits a single compressed stream into exact Buddy blocks and preserves its tail',async()=>{
  const raw=new Uint8Array(2*MAX_BLOCK+13071);
  for(let i=0;i<raw.length;i+=65536)crypto.getRandomValues(raw.subarray(i,Math.min(i+65536,raw.length)));
  const compressed=new Blob([raw]).stream().pipeThrough(new CompressionStream('deflate'));
  const reader=compressed.getReader();const stored:Uint8Array[]=[];
  const splitter=new BlockSplitter(async(block)=>{stored.push(block.slice());return hashBlock(block);});
  while(true){const chunk=await reader.read();if(chunk.done)break;await splitter.push(chunk.value);}await splitter.finish();
  expect(stored.length).toBeGreaterThan(2);expect(stored[0].length).toBe(MAX_BLOCK);
  for(const block of stored)expect(block.length>=MIN_BLOCK && block.length<=MAX_BLOCK && !(block.length&(block.length-1))).toBe(true);
  const bytes=stored.map((block,i)=>block.slice(0,splitter.blocks[i].bytes));
  const restored=await new Response(new Blob(bytes).stream().pipeThrough(new DecompressionStream('deflate'))).arrayBuffer();
  expect(new Uint8Array(restored)).toEqual(raw);
  expect(splitter.compressedSize).toBe(splitter.blocks.reduce((n,b)=>n+b.bytes,0));
});
test('empty file produces a valid compressed stream; metadata padding respects classes',async()=>{
  const input=new Blob([]).stream().pipeThrough(new CompressionStream('deflate'));
  const bytes=new Uint8Array(await new Response(input).arrayBuffer());const blocks:Uint8Array[]=[];
  const splitter=new BlockSplitter(async b=>{blocks.push(b.slice());return hashBlock(b);});await splitter.push(bytes);await splitter.finish();
  expect(blocks.length).toBe(1);expect(blocks[0].length).toBe(MIN_BLOCK);expect(splitter.blocks[0].bytes).toBe(bytes.length);
  expect(pad(new Uint8Array(4097)).length).toBe(8192);
  expect(()=>pad(new Uint8Array(MAX_BLOCK+1))).toThrow();
});
