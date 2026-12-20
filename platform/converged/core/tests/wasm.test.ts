import {beforeAll, expect, test} from 'bun:test';
import {initCore, generateCSS, encodeFrame, encodeEnvelope, decodeEnvelope, readNode} from '../src/wasm';
import {createStore, createEvent} from '../src/state';
import {MessageDecoder} from '../src/messages';
import {connectWebTransport} from '../src/webtransport';

beforeAll(async () => initCore(await Bun.file(new URL('../wasm/zig-out/bin/converged-core.wasm', import.meta.url)).arrayBuffer()));
test('WASM event graph updates stores and handles reentrant writes', () => {
  const add = createEvent<number>();
  const store = createStore(1).on(add, (state, n) => state + n);
  const seen: number[] = [];
  const unsubscribe = store.subscribe(() => { seen.push(store.get()); if (store.get() === 3) add.emit(1); });
  add.emit(2); expect(store.get()).toBe(4); expect(readNode(store.node)).toBe(4); expect(seen).toEqual([3,4]);
  unsubscribe(); add.emit(2); expect(store.get()).toBe(6); expect(seen).toEqual([3,4]);
  store.dispose(); add.dispose();
});
test('serialized states reject cycles before changing snapshots', () => {
  const state = createStore<any>({x:1}); const bad:any = {}; bad.self = bad;
  expect(() => state.set(bad)).toThrow(); expect(state.get()).toEqual({x:1}); state.dispose();
});
test('zuno CSS rules include direct variants and media', () => {
  const css = generateCSS('px-4 hover:bg-red md:focus:rounded unknown-class');
  expect(css).toContain('.px-4 { padding-left: 1rem; padding-right: 1rem; }');
  expect(css).toContain('.hover\\:bg-red:hover { background-color: #ef4444; }');
  expect(css).toContain('@media (min-width: 768px) {.md\\:focus\\:rounded:focus { border-radius: 0.25rem; }}');
  expect(css).not.toContain('unknown-class');
});
test('Detonation frames and Capn Proto envelopes round-trip and detect truncation', () => {
  const payload = new TextEncoder().encode('привет');
  const envelope = encodeEnvelope({kind:'request', request_id:'req:42', to:{target:'services',service:'code'}, method:'get', deadline_ms:5000});
  const first = encodeFrame(envelope, payload); const second = encodeFrame(envelope, new Uint8Array());
  const decoder = new MessageDecoder();
  expect(decoder.push(first.slice(0, 6))).toEqual([]);
  const messages = decoder.push(new Uint8Array([...first.slice(6), ...second]));
  expect(messages.length).toBe(2); expect(decodeEnvelope(messages[0].envelope).request_id).toBe('req:42');
  expect(new TextDecoder().decode(messages[0].payload)).toBe('привет'); decoder.finish();
  expect(() => new MessageDecoder().push(Uint8Array.of(0,1,0,1,0,0,0,0))).toThrow();
  const truncated = new MessageDecoder(); truncated.push(first.slice(0,5)); expect(() => truncated.finish()).toThrow();
});
test('NRPC envelope matches the existing Capn Proto golden bytes', () => {
  const env = {kind:'request' as const, request_id:'r-42', to:{target:'core',service:'assistants'}, from:{target:'ws',service:'17'}, method:'createSession', scope:'tenant-a', user:'u-7', codec:'json' as const, seq:0, fin:false, deadline_ms:15000};
  const expected = '00000000190000000000000002000700010000000000000000000000983a0000' +
    '190000002a000000180000000000020028000000000002003500000072000000' +
    '390000004a0000003d000000220000000000000000000000722d343200000000' +
    '050000002a000000050000005a000000636f726500000000617373697374616e' +
    '7473000000000000050000001a000000050000001a0000007773000000000000' +
    '313700000000000063726561746553657373696f6e00000074656e616e742d61' +
    '0000000000000000752d370000000000';
  expect(Buffer.from(encodeEnvelope(env)).toString('hex')).toBe(expected);
});
test('WebTransport adapter uses one NRPC stream per call', async () => {
  const original = (globalThis as any).WebTransport;
  let request: Uint8Array | undefined;
  const response = encodeFrame(encodeEnvelope({kind:'response', request_id:'r1'}), new TextEncoder().encode('ok'));
  (globalThis as any).WebTransport = class {
    ready = Promise.resolve(); closed = Promise.resolve();
    async createBidirectionalStream() {
      let delivered = false;
      return {writable:{getWriter:()=>({write:async (data:Uint8Array)=>{request=data;},close:async()=>{},releaseLock(){}})}, readable:{getReader:()=>({read:async()=>delivered ? {done:true} : (delivered=true,{done:false,value:response}),releaseLock(){}})}};
    }
    close() {}
  };
  try {
    const transport = await connectWebTransport('https://example.test');
    const result = await transport.call({kind:'request',request_id:'r1',to:{target:'services',service:'code'},method:'get'}, new TextEncoder().encode('[]'));
    expect(new TextDecoder().decode(result.payload)).toBe('ok');
    const [message] = new MessageDecoder().push(request!);
    expect(decodeEnvelope(message.envelope).method).toBe('get');
    transport.close();
  } finally { (globalThis as any).WebTransport = original; }
});
