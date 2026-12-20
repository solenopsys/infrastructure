import {MAX_BLOCK,pad,putBlock,putObject} from '../../../files/web/src/transfer';
type Start={id:string;title:string;created:string;file:File;mime:string;thumbnail:Uint8Array;duration:number|null};
self.onmessage=(event:MessageEvent<Start>)=>{void upload(event.data);};
async function upload({id,title,created,file,mime,thumbnail,duration}:Start){
  try{
    const blocks:{hash:string;bytes:number}[]=[];let buffer=new Uint8Array(MAX_BLOCK),used=0,uploaded=0;
    async function emit(){
      if(!used)return;
      const block=used===MAX_BLOCK?buffer:pad(buffer.subarray(0,used));
      const hash=await putBlock(block);blocks.push({hash,bytes:used});uploaded+=used;
      self.postMessage({type:'progress',uploaded,total:file.size});buffer=new Uint8Array(MAX_BLOCK);used=0;
    }
    const reader=file.stream().getReader();
    try{
      for(;;){const result=await reader.read();if(result.done)break;let offset=0;const chunk=result.value;
        while(offset<chunk.length){const count=Math.min(MAX_BLOCK-used,chunk.length-offset);buffer.set(chunk.subarray(offset,offset+count),used);used+=count;offset+=count;if(used===MAX_BLOCK)await emit();}
      }
      await emit();
    }finally{reader.releaseLock();}
    self.postMessage({type:'phase',phase:'Publishing…'});
    const thumbnailHash=await putBlock(pad(thumbnail));
    const meta={schema:'tube/media-v1',mime,size:file.size,blocks,thumbnail:{hash:thumbnailHash,bytes:thumbnail.length,mime:'image/jpeg'},duration};
    const hash=await putObject(meta);
    const response=await fetch('/api/items',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({id,title,created,meta:hash})});
    const body=await response.json();if(!response.ok)throw new Error(body.error||'Could not publish');
    self.postMessage({type:'complete',id});
  }catch(error){self.postMessage({type:'error',error:error instanceof Error?error.message:String(error)});}
}
