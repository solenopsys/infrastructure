import { createStore } from './state';

export type Page<T> = { items: T[]; total: number };
export type Query = { offset: number; limit: number; filters: Record<string, string>; sort?: { key: string; direction: 'asc' | 'desc' } };
export type Column<T> = { id: string; title: string; value: (row: T) => string };
export type InfinityDefinition<T> = { id: string; columns: readonly Column<T>[]; key: (row: T) => string; load: (query: Query) => Promise<Page<T>>; pageSize?: number };
export type InfinityState<T> = { items: T[]; total: number; loading: boolean; error: string | null; initialized: boolean; hasMore: boolean; filters: Record<string, string>; sort?: Query['sort']; scrollTop: number };

/** Visible fixed-height rows plus a small overscan, independent of the renderer. */
export function visibleRows(count: number, scrollTop: number, height: number, rowHeight = 42, overscan = 5) {
  const start = Math.max(0, Math.floor(scrollTop / rowHeight) - overscan);
  const end = Math.min(count, Math.ceil((scrollTop + height) / rowHeight) + overscan);
  return { start: Math.min(start, count), end: Math.max(Math.min(start, count), end), before: Math.min(start, count) * rowHeight, after: (count - Math.max(Math.min(start, count), end)) * rowHeight };
}

/** An Infinity projection owns paging and query state; rendering is a host concern. */
export function createInfinity<T>(definition: InfinityDefinition<T>) {
  const state = createStore<InfinityState<T>>({ items: [], total: 0, loading: false, error: null, initialized: false, hasMore: true, filters: {}, scrollTop: 0 });
  let generation = 0;
  async function load(append: boolean) {
    const before = state.get();
    if (append && (before.loading || !before.hasMore)) return;
    const current = ++generation;
    const offset = append ? before.items.length : 0;
    state.set({ ...before, loading: true, error: null });
    try {
      const page = await definition.load({ offset, limit: definition.pageSize ?? 30, filters: before.filters, sort: before.sort });
      if (current !== generation) return;
      const items = append ? [...before.items, ...page.items] : page.items;
      state.set({ ...state.get(), items, total: page.total, loading: false, initialized: true, hasMore: page.items.length > 0 && items.length < page.total });
    } catch (error) {
      if (current !== generation) return;
      state.set({ ...state.get(), loading: false, initialized: true, error: error instanceof Error ? error.message : String(error) });
    }
  }
  return {
    definition, state,
    refresh: () => load(false),
    loadMore: () => load(true),
    setFilters(filters: Record<string, string>) { state.set({ ...state.get(), filters, scrollTop: 0 }); return load(false); },
    setSort(sort: Query['sort']) { state.set({ ...state.get(), sort, scrollTop: 0 }); return load(false); },
    setScrollTop(scrollTop: number) { state.set({ ...state.get(), scrollTop: Math.max(0, scrollTop) }); },
    dispose() { generation++; },
  };
}
