import {BlockSplitter, putBlock, putObject} from './transfer';
type Start = {type:'start'; id:string; parent:string; file:File; created:string};
let abort:AbortController|undefined;
self.onmessage = (event:MessageEvent<Start | {type:'cancel'}>) => {
  if(event.data.type==='cancel') {abort?.abort();return;}
  void upload(event.data);
};
async function upload({id,parent,file,created}:Start) {
  abort=new AbortController();const signal=abort.signal;
  try {
    let read=0;
    const progress = new TransformStream<Uint8Array,Uint8Array>({transform(chunk,controller){
      if(signal.aborted) throw new DOMException('Cancelled','AbortError');
      read+=chunk.length; self.postMessage({type:'progress',id,read,total:file.size});controller.enqueue(chunk);
    }});
    const stream = file.stream().pipeThrough(progress).pipeThrough(new CompressionStream('deflate'));
    const reader=stream.getReader();
    const splitter=new BlockSplitter(async block=>putBlock(block,signal));
    try {
      while(true) {const item=await reader.read();if(item.done)break;await splitter.push(item.value);}
      await splitter.finish();
    } finally {reader.releaseLock();}
    if(signal.aborted) throw new DOMException('Cancelled','AbortError');
    self.postMessage({type:'phase',id,phase:'saving'});
    const meta={schema:'files/file-v1',name:file.name,mime:file.type || 'application/octet-stream',size:file.size,codec:'deflate',compressed_size:splitter.compressedSize,blocks:splitter.blocks};
    const hash=await putObject(meta,signal);
    const response=await fetch('/api/entries',{method:'POST',headers:{'Content-Type':'application/json'},signal,body:JSON.stringify({id,parent,name:file.name,kind:'file',meta:hash,created})});
    const result=await response.json();if(!response.ok)throw new Error(result.error || 'Cannot publish file');
    self.postMessage({type:'complete',id,meta:hash,blocks:splitter.blocks.length});
  } catch(error) {self.postMessage({type:'error',id,error:error instanceof Error ? error.message : String(error)});}
}
