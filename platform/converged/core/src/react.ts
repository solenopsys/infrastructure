import { visibleRows, type createInfinity } from './infinity';

/** Bind the host's React instance to the renderer-independent projection. */
export function createInfinityView(React: typeof import('react')) {
  return function InfinityView<T>({ controller, onSelect, selectedKey }: { controller: ReturnType<typeof createInfinity<T>>; onSelect?: (row: T) => void; selectedKey?: string }) {
    const state = React.useSyncExternalStore(controller.state.subscribe, controller.state.get, controller.state.get);
    const ref = React.useRef<HTMLDivElement>(null);
    const [height, setHeight] = React.useState(420);
    React.useEffect(() => {
      const element = ref.current;
      if (!element) return;
      element.scrollTop = controller.state.get().scrollTop;
      const measure = () => setHeight(element.clientHeight || 420);
      measure();
      const observer = new ResizeObserver(measure);
      observer.observe(element);
      return () => observer.disconnect();
    }, [controller]);
    React.useEffect(() => {
      if (ref.current && state.scrollTop === 0 && ref.current.scrollTop !== 0) ref.current.scrollTop = 0;
    }, [state.scrollTop]);
    const visible = visibleRows(state.items.length, state.scrollTop, height);
    const spacer = (key: string, pixels: number) => pixels > 0 ? React.createElement('tr', {key, 'aria-hidden': true}, React.createElement('td', {colSpan: controller.definition.columns.length, style: {height: pixels, padding: 0, border: 0}})) : null;
    return React.createElement('div', { className: 'table-wrap infinity-view', ref,
      onScroll: (event: React.UIEvent<HTMLDivElement>) => {
        const el = event.currentTarget;
        controller.setScrollTop(el.scrollTop);
        if (el.scrollHeight - el.scrollTop - el.clientHeight < 120) void controller.loadMore();
      } },
      React.createElement('table', null,
        React.createElement('thead', null, React.createElement('tr', null, ...controller.definition.columns.map(c => React.createElement('th', { key: c.id }, c.title)))),
        React.createElement('tbody', null, spacer('before', visible.before), ...state.items.slice(visible.start, visible.end).map(row => {
          const key = controller.definition.key(row);
          return React.createElement('tr', { key, className: `${onSelect ? 'clickable' : ''} ${selectedKey === key ? 'selected' : ''}`, onClick: onSelect ? () => onSelect(row) : undefined }, ...controller.definition.columns.map(c => React.createElement('td', { key: c.id }, c.value(row))));
        }), spacer('after', visible.after), !state.loading && state.items.length === 0 ? React.createElement('tr', { key: 'empty' }, React.createElement('td', { colSpan: controller.definition.columns.length }, state.error || 'No results')) : null)),
      state.error && state.items.length > 0 ? React.createElement('p', { role: 'alert' }, state.error) : null,
      state.hasMore && state.initialized ? React.createElement('button', { type: 'button', disabled: state.loading, onClick: () => void controller.loadMore() }, state.loading ? 'Loading…' : 'Load more') : null);
  };
}
