/** One WASM instance shared by state, CSS, and ordered-stream framing. */
type CoreExports = {
  memory: WebAssembly.Memory;
  alloc(n: number): number; dealloc(p: number, n: number): void;
  node_create(store: number, p: number, n: number): number;
  node_delete(id: number): void; node_write(id: number, p: number, n: number): number;
  node_link(source: number, target: number): number;
  node_ptr(id: number): number; node_len(id: number): number;
  css_generate(p: number, n: number): number;
  frame_encode(env: number, envLen: number, p: number, n: number): number;
  frame_size(p: number, n: number): number;
  envelope_encode(p: number, n: number): number; envelope_decode(p: number, n: number): number;
  result_ptr(): number; result_len(): number;
};
const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', {fatal: true});
let core: CoreExports | undefined;
let initializing: Promise<void> | undefined;
const callbacks = new Map<number, (value: unknown) => void>();
let callbackError: unknown;
let writes = 0;
export async function initCore(source?: BufferSource | Response | Promise<Response>): Promise<void> {
  if (core) return;
  if (initializing) return initializing;
  initializing = (async () => {
    const input = await (source ?? fetch('/converged-core.wasm'));
    if (input instanceof Response && !input.ok) throw new Error(`Cannot load Converged WASM: HTTP ${input.status}`);
    const bytes = input instanceof Response ? await input.arrayBuffer() : input;
    let instance: WebAssembly.Instance;
    const result = await WebAssembly.instantiate(bytes, {host: {notify(id: number, ptr: number, len: number) {
      try { const text = decoder.decode(new Uint8Array(instance.exports.memory.buffer, ptr, len)); callbacks.get(id)?.(JSON.parse(text)); }
      catch (error) { callbackError ??= error; }
    }}});
    instance = result.instance;
    core = instance.exports as unknown as CoreExports;
  })();
  try { await initializing; } catch (error) { initializing = undefined; throw error; }
}
function exports_(): CoreExports { if (!core) throw new Error('Converged WASM is not initialized; await initCore() before creating a surface'); return core; }
function withBytes<T>(bytes: Uint8Array, f: (p: number, n: number) => T): T {
  const c = exports_(); const allocation = Math.max(1, bytes.length); const p = c.alloc(allocation);
  if (!p) throw new Error('Converged WASM allocation failed');
  try { new Uint8Array(c.memory.buffer, p, bytes.length).set(bytes); return f(p, bytes.length); }
  finally { c.dealloc(p, allocation); }
}
function json(value: unknown): Uint8Array {
  const text = JSON.stringify(value === undefined ? null : value);
  if (text === undefined) throw new TypeError('Converged values must be JSON serializable');
  return encoder.encode(text);
}
export function assertSerializable(value: unknown): void { json(value); }
export function createNode(value: unknown, store: boolean, callback: (value: unknown) => void): number {
  const id = withBytes(json(value), (p, n) => exports_().node_create(store ? 1 : 0, p, n));
  if (!id) throw new Error('Converged node allocation failed');
  callbacks.set(id, callback); return id;
}
export function deleteNode(id: number): void { callbacks.delete(id); exports_().node_delete(id); }
export function readNode(id: number): unknown {
  const c = exports_(); const ptr = c.node_ptr(id); const len = c.node_len(id);
  if (!ptr || !len) throw new Error('Invalid Converged node');
  return JSON.parse(decoder.decode(new Uint8Array(c.memory.buffer, ptr, len)));
}
export function linkNodes(source: number, target: number): void { if (!exports_().node_link(source, target)) throw new Error('Cannot connect Converged nodes'); }
export function writeNode(id: number, value: unknown): void {
  writes++;
  try { withBytes(json(value), (p,n) => { if (!exports_().node_write(id,p,n)) throw new Error('Converged propagation failed'); }); }
  finally { writes--; }
  if (!writes && callbackError !== undefined) { const err = callbackError; callbackError = undefined; throw err; }
}
export function generateCSS(classes: string): string {
  return withBytes(encoder.encode(classes), (p,n) => {
    const c = exports_(); if (!c.css_generate(p,n)) throw new Error('Invalid Converged CSS class or variant');
    return decoder.decode(new Uint8Array(c.memory.buffer,c.result_ptr(),c.result_len()));
  });
}
export function encodeFrame(envelope: Uint8Array, payload: Uint8Array): Uint8Array {
  return withBytes(envelope, (e,en) => withBytes(payload, (p,n) => { const c=exports_(); if (!c.frame_encode(e,en,p,n)) throw new RangeError('Frame exceeds transport limits'); return new Uint8Array(c.memory.buffer,c.result_ptr(),c.result_len()).slice(); }));
}
export function frameSize(bytes: Uint8Array): number { return withBytes(bytes, (p,n) => exports_().frame_size(p,n)); }
export type Envelope = { kind: 'request' | 'response' | 'error' | 'event' | 'stream_chunk' | 'system'; request_id?: string; to?: {target?: string; service?: string}; from?: {target?: string; service?: string}; method?: string; scope?: string; user?: string; auth?: string; codec?: 'json' | 'capnp' | 'raw'; seq?: number; fin?: boolean; deadline_ms?: number; error_code?: string };
export function encodeEnvelope(value: Envelope): Uint8Array {
  return withBytes(json(value), (p,n) => { const c=exports_(); if (!c.envelope_encode(p,n)) throw new Error('Invalid NRPC envelope'); return new Uint8Array(c.memory.buffer,c.result_ptr(),c.result_len()).slice(); });
}
export function decodeEnvelope(bytes: Uint8Array): Envelope {
  return withBytes(bytes, (p,n) => { const c=exports_(); if (!c.envelope_decode(p,n)) throw new Error('Invalid NRPC envelope'); return JSON.parse(decoder.decode(new Uint8Array(c.memory.buffer,c.result_ptr(),c.result_len()))); });
}
