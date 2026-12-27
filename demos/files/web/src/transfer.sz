export const MAX_BLOCK = 1024 * 1024;
export const MIN_BLOCK = 4096;
export type BlockRef = {hash:string; bytes:number};

/** Split a continuous compressed stream into exact Buddy blocks. */
export class BlockSplitter {
  private buffer = new Uint8Array(MAX_BLOCK);
  private used = 0;
  readonly blocks: BlockRef[] = [];
  compressedSize = 0;
  constructor(private save: (block:Uint8Array, used:number)=>Promise<string>) {}
  private async emit(length:number, capacity:number) {
    const block = new Uint8Array(capacity);
    block.set(this.buffer.subarray(0,length));
    const hash = await this.save(block,length);
    this.blocks.push({hash,bytes:length}); this.compressedSize+=length;
    this.buffer.copyWithin(0,length,this.used); this.used-=length;
  }
  async push(chunk:Uint8Array) {
    let offset=0;
    while(offset<chunk.length) {
      const take=Math.min(MAX_BLOCK-this.used,chunk.length-offset);
      this.buffer.set(chunk.subarray(offset,offset+take),this.used);
      this.used+=take; offset+=take;
      if(this.used===MAX_BLOCK) await this.emit(MAX_BLOCK,MAX_BLOCK);
    }
  }
  async finish() {
    while(this.used>=MIN_BLOCK) {
      const size=2 ** Math.floor(Math.log2(this.used));
      await this.emit(size,size);
    }
    if(this.used) await this.emit(this.used,MIN_BLOCK);
  }
}
export async function hashBlock(bytes:Uint8Array) {
  const digest=await crypto.subtle.digest('SHA-256',bytes);
  return Array.from(new Uint8Array(digest),x=>x.toString(16).padStart(2,'0')).join('');
}
export function pad(bytes:Uint8Array) {
  if(bytes.length>MAX_BLOCK) throw new Error('Metadata exceeds one Buddy block');
  const capacity=Math.max(MIN_BLOCK,2 ** Math.ceil(Math.log2(Math.max(bytes.length,1))));
  const result=new Uint8Array(capacity); result.set(bytes); return result;
}
export async function putBlock(block:Uint8Array, signal?:AbortSignal) {
  const expected=await hashBlock(block);
  const response=await fetch('/api/blocks',{method:'PUT',headers:{'Content-Type':'application/octet-stream'},body:block,signal});
  const data=await response.json();
  if(!response.ok) throw new Error(data.error || `Upload failed (${response.status})`);
  if(data.hash!==expected) throw new Error('Block hash mismatch');
  return expected;
}
export async function putObject(object:unknown, signal?:AbortSignal) {
  return putBlock(pad(new TextEncoder().encode(JSON.stringify(object))),signal);
}
