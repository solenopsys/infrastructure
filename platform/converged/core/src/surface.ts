/** A surface declares components and projections independently of a renderer. */
export type Surface = { id: string; title: string; components: Record<string, unknown>; projections: Record<string, unknown> };
export function defineSurface<T extends Surface>(surface: T): T { return surface; }
export function createRegistry() {
  const surfaces = new Map<string, Surface>();
  return {
    register(surface: Surface) {
      if (surfaces.has(surface.id)) throw new Error(`Surface already registered: ${surface.id}`);
      surfaces.set(surface.id, surface);
      return () => { if (surfaces.get(surface.id) === surface) surfaces.delete(surface.id); };
    },
    get: (id: string) => surfaces.get(id),
    list: () => [...surfaces.values()],
  };
}
