import {encodeFrame, MessageDecoder} from './messages';
import {encodeEnvelope, decodeEnvelope, type Envelope} from './wasm';
/** One Detonation NRPC frame per bidirectional WT stream. The endpoint must
 * actually offer WebTransport and implement the Detonation NRPC protocol. */
export async function connectWebTransport(url: string, options?: object) {
  const WT = (globalThis as any).WebTransport;
  if (!WT) throw new Error('WebTransport is unavailable in this environment');
  const transport = new WT(url, options);
  await transport.ready;
  return {
    async call(request: Envelope, payload: Uint8Array) {
      if (request.kind !== 'request' || !request.request_id) throw new Error('NRPC request ID required');
      const stream = await transport.createBidirectionalStream();
      const writer = stream.writable.getWriter();
      try { await writer.write(encodeFrame(encodeEnvelope(request), payload)); await writer.close(); }
      finally { writer.releaseLock(); }
      const reader = stream.readable.getReader();
      const decoder = new MessageDecoder();
      let result: {envelope: Envelope; payload: Uint8Array} | undefined;
      try {
        for (;;) {
          const {done, value} = await reader.read();
          if (done) { decoder.finish(); break; }
          for (const message of decoder.push(value)) {
            if (result) throw new Error('Multiple NRPC responses on one stream');
            result = {envelope: decodeEnvelope(message.envelope), payload: message.payload};
          }
        }
      } finally { reader.releaseLock(); }
      if (!result || result.envelope.request_id !== request.request_id || !['response', 'error'].includes(result.envelope.kind)) throw new Error('Invalid NRPC response');
      if (result.envelope.kind === 'error') throw new Error(result.envelope.error_code || 'NRPC request failed');
      return result;
    },
    close() { transport.close(); },
    closed: transport.closed as Promise<void>,
  };
}
