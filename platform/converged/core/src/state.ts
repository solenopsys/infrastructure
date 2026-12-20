/** Host-independent observable state. Subscribers are notified in registration order. */
export function createStore<T>(initial: T) {
  let value = initial;
  const listeners = new Set<() => void>();
  return {
    get: () => value,
    set(next: T) {
      if (Object.is(value, next)) return;
      value = next;
      for (const listener of [...listeners]) listener();
    },
    subscribe(listener: () => void) {
      listeners.add(listener);
      return () => { listeners.delete(listener); };
    },
  };
}

export function createEvent<T>() {
  const listeners = new Set<(value: T) => void>();
  return {
    emit(value: T) { for (const listener of [...listeners]) listener(value); },
    subscribe(listener: (value: T) => void) {
      listeners.add(listener);
      return () => { listeners.delete(listener); };
    },
  };
}
