import {hashBlock} from './transfer';

export type DownloadEntry = {name:string;meta:string};
type FileMeta = {schema:string;name:string;mime:string;size:number;codec:string;compressed_size:number;blocks:{hash:string;bytes:number}[]};
export type DownloadProgress = {stage:'metadata'|'downloading'|'saving';bytes:number;totalBytes:number;blocks:number;totalBlocks:number};
export type DownloadResult = {kind:'saved'} | {kind:'blob';blob:Blob};
type FileHandle = {createWritable():Promise<{write(data:Uint8Array):Promise<void>;close():Promise<void>;abort():Promise<void>}>};

/** Reconstruct one file; only one compressed block is fetched at a time. */
export async function downloadFile(entry:DownloadEntry, options:{handle?:FileHandle;signal?:AbortSignal;onProgress:(progress:DownloadProgress)=>void}):Promise<DownloadResult> {
  const {signal,onProgress}=options;
  let progress:DownloadProgress={stage:'metadata',bytes:0,totalBytes:0,blocks:0,totalBlocks:0};
  onProgress(progress);
  const response=await fetch(`/api/metadata/${entry.meta}`,{signal});
  if(!response.ok) throw new Error(`Cannot read file metadata (HTTP ${response.status})`);
  const meta:FileMeta=await response.json();
  if(meta.schema!=='files/file-v1'||meta.codec!=='deflate'||!Array.isArray(meta.blocks)||!meta.blocks.length||!Number.isSafeInteger(meta.size)||meta.size<0||!Number.isSafeInteger(meta.compressed_size)||meta.compressed_size<1) throw new Error('Unsupported or invalid file metadata');
  progress={stage:'downloading',bytes:0,totalBytes:meta.compressed_size,blocks:0,totalBlocks:meta.blocks.length};onProgress(progress);
  const decompressor=new DecompressionStream('deflate');
  let writable:Awaited<ReturnType<FileHandle['createWritable']>>|null=null;
  if(options.handle){
    try{writable=await options.handle.createWritable();}
    catch(error){if((error as Error)?.name==='AbortError')throw error;}
  }
  let index=0;
  const compressed=new ReadableStream<Uint8Array>({async pull(controller){
    try {
      if(signal?.aborted)throw new DOMException('Cancelled','AbortError');
      if(index>=meta.blocks.length){controller.close();return;}
      const ref=meta.blocks[index];
      if(!ref||typeof ref.hash!=='string'||!/^[0-9a-f]{64}$/.test(ref.hash)||!Number.isInteger(ref.bytes)||ref.bytes<1||ref.bytes>1024*1024)throw new Error('Invalid block reference');
      const res=await fetch(`/api/blocks/${ref.hash}`,{signal});
      if(!res.ok)throw new Error(`Cannot read block (HTTP ${res.status})`);
      const bytes=new Uint8Array(await res.arrayBuffer());
      if(await hashBlock(bytes)!==ref.hash || ref.bytes>bytes.length || bytes.subarray(ref.bytes).some(x=>x!==0))throw new Error('Block integrity check failed');
      index++;progress={...progress,bytes:progress.bytes+ref.bytes,blocks:index};
      if(progress.bytes>meta.compressed_size)throw new Error('Compressed size mismatch');
      onProgress(progress);controller.enqueue(bytes.slice(0,ref.bytes));
    }catch(error){controller.error(error);}
  }});
  const reader=compressed.pipeThrough(decompressor).getReader();
  const chunks:Uint8Array[]=[];let size=0;
  try {
    for(;;){
      if(signal?.aborted)throw new DOMException('Cancelled','AbortError');
      const item=await reader.read();if(item.done)break;
      size+=item.value.length;if(size>meta.size)throw new Error('File size mismatch');
      if(writable)await writable.write(item.value);else chunks.push(item.value);
    }
    if(size!==meta.size||progress.bytes!==meta.compressed_size)throw new Error('File size mismatch');
    progress={...progress,stage:'saving'};onProgress(progress);
    if(writable){await writable.close();return {kind:'saved'};}
    return {kind:'blob',blob:new Blob(chunks,{type:meta.mime})};
  }catch(error){
    await reader.cancel(error).catch(()=>{});
    if(writable)await writable.abort().catch(()=>{});
    throw error;
  }finally{reader.releaseLock();}
}
