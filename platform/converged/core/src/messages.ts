import {encodeFrame, frameSize} from './wasm';
export type Message = {envelope: Uint8Array; payload: Uint8Array};
/** Incremental ordered-stream decoder; rejects invalid and oversized frames. */
export class MessageDecoder {
  private pending = new Uint8Array(0);
  push(chunk: Uint8Array): Message[] {
    const joined = new Uint8Array(this.pending.length + chunk.length);
    joined.set(this.pending); joined.set(chunk, this.pending.length);
    const messages: Message[] = []; let offset = 0;
    while (offset < joined.length) {
      const size = frameSize(joined.subarray(offset));
      if (size < 0) { this.pending = new Uint8Array(0); throw new Error('Invalid Converged frame'); }
      if (!size) break;
      const view = new DataView(joined.buffer, joined.byteOffset + offset, size);
      const envelopeLength = view.getUint32(0);
      messages.push({envelope: joined.slice(offset + 8, offset + 8 + envelopeLength), payload: joined.slice(offset + 8 + envelopeLength, offset + size)});
      offset += size;
    }
    this.pending = joined.slice(offset); return messages;
  }
  finish() { if (this.pending.length) throw new Error('Truncated Converged frame'); }
}
export {encodeFrame};
