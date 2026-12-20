import {assertSerializable, createNode, deleteNode, linkNodes, writeNode} from './wasm';

type Event<T> = { emit(value: T): void; subscribe(listener: (value: T) => void): () => void; readonly node: number; dispose(): void };
/** State is stored in WASM; JS holds a stable snapshot and executes callbacks. */
export function createStore<T>(initial: T) {
  let value = initial;
  const listeners = new Set<() => void>();
  const reducers: number[] = [];
  let disposed = false;
  const check = () => { if (disposed) throw new Error('Converged store has been disposed'); };
  const node = createNode(initial, true, () => { for (const listener of [...listeners]) listener(); });
  return {
    node,
    get: () => { check(); return value; },
    set(next: T) {
      check();
      if (Object.is(value, next)) return;
      assertSerializable(next); value = next;
      writeNode(node, next);
    },
    subscribe(listener: () => void) { check(); listeners.add(listener); return () => { listeners.delete(listener); }; },
    on<E>(event: Event<E>, reducer: (state: T, payload: E) => T) {
      check();
      const receiver = createNode(null, false, payload => {
        const next = reducer(value, payload as E);
        if (!Object.is(value, next)) { assertSerializable(next); value = next; writeNode(node, next); }
      });
      try { linkNodes(event.node, receiver); } catch (error) { deleteNode(receiver); throw error; }
      reducers.push(receiver); return this;
    },
    dispose() { if (disposed) return; disposed = true; for (const receiver of reducers) deleteNode(receiver); listeners.clear(); deleteNode(node); },
  };
}
export function createEvent<T>(): Event<T> {
  const listeners = new Set<(value: T) => void>();
  let disposed = false;
  const check = () => { if (disposed) throw new Error('Converged event has been disposed'); };
  const node = createNode(null, false, value => { for (const listener of [...listeners]) listener(value as T); });
  return { get node() { return disposed ? 0 : node; }, emit(value: T) { check(); writeNode(node, value); }, subscribe(listener) { check(); listeners.add(listener); return () => { listeners.delete(listener); }; }, dispose() { if (disposed) return; disposed = true; listeners.clear(); deleteNode(node); } };
}
