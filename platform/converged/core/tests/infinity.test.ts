import { beforeAll, expect, test } from 'bun:test';
import { createInfinity, visibleRows } from '../src/infinity';
import { createRegistry } from '../src/surface';
import { initCore } from '../src/wasm';

beforeAll(async () => initCore(await Bun.file(new URL('../wasm/zig-out/bin/converged-core.wasm', import.meta.url)).arrayBuffer()));

test('pages and filters a projection', async () => {
  const table = createInfinity({ id: 'parts', columns: [], key: (x: number) => String(x), pageSize: 2, load: async ({offset, limit, filters}) => {
    const data = filters.q ? [3] : [1, 2, 3];
    return {items: data.slice(offset, offset + limit), total: data.length};
  }});
  await table.refresh(); expect(table.state.get().items).toEqual([1, 2]);
  await table.loadMore(); expect(table.state.get().items).toEqual([1, 2, 3]);
  expect(table.state.get().hasMore).toBe(false);
  await table.setFilters({q: '3'}); expect(table.state.get().items).toEqual([3]);
});

test('a stale response cannot overwrite newer filters', async () => {
  let resolveOld!: (page: {items: string[]; total: number}) => void;
  const table = createInfinity({ id: 'test', columns: [], key: (x: string) => x, load: ({filters}) => filters.q ? Promise.resolve({items: ['new'], total: 1}) : new Promise(resolve => { resolveOld = resolve; }) });
  const old = table.refresh(); await table.setFilters({q: 'new'}); resolveOld({items: ['old'], total: 1}); await old;
  expect(table.state.get().items).toEqual(['new']);
});

test('surface identities are unique and removable', () => {
  const r = createRegistry(); const remove = r.register({id:'one', title:'One', components:{}, projections:{}});
  expect(() => r.register({id:'one', title:'Another', components:{}, projections:{}})).toThrow();
  remove(); expect(r.get('one')).toBeUndefined();
});

test('virtual rows keep the visible range and spacer heights bounded', () => {
  expect(visibleRows(100, 420, 420, 42, 2)).toEqual({start:8, end:22, before:336, after:3276});
  expect(visibleRows(3, 5000, 420).start).toBe(3);
});
