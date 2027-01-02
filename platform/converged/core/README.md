# Converged core

One freestanding Native Z module compiled to WebAssembly backs the first version of three shared mechanisms:

- Event and store nodes, their links and propagation live in WASM. Values crossing the boundary are JSON; the JS host keeps stable snapshots for UI frameworks and runs subscribers and reducers. `createEvent`, `createStore` and `store.on(event, reducer)` are a small Effector-inspired subset, not Effector API or scheduling compatibility. Explicitly dispose events and stores when their owner is finished. Values should be immutable, JSON-serializable data.
- CSS generation uses the shared `zuno` parser, utility registry, and variant registry (`src/zuno/`, reused by `platform/converged/native`). It supports Flex/Grid layout, spacing/sizing/arbitrary values (`w-[260px]`, `h-[calc(100dvh_-_68px)]`), semantic `--cv-*` theme tokens (`bg-panel`, `text-ink`, `text-body`, `bg-wash`, `border-line`, `text-accent`, ...), typography, borders/radii/shadows/transforms, and pseudo/media/data variants (`hover:`, `focus-visible:`, `sm:`..`2xl:`, `dark:`, `selected:`, `open:`), with incremental deduplication via `css_register`. Unknown base utilities are omitted cleanly; invalid/unknown variants fail. This is a focused base utility core, not full UnoCSS.
- NRPC frame boundaries and the existing Detonation Cap'n Proto envelope codec run in WASM. The frame layout is shared with `rutines/quic-transport/src/frame.zig` (64 KiB envelope and 2 MiB payload limits here). The browser WebTransport adapter uses one bidirectional stream per call and needs a WebTransport endpoint that speaks this NRPC protocol.
- Browser block & SPA runtime (`blocks.sz`, `sw.sz`, `router.sz`): content-addressed BuddyBlock client with SHA-256 verification and two-tier caching (in-memory + browser Cache API), pure metablock-driven blob assembly (`raw`/`gzip`/`deflate`/`br` without per-block headers), a Service Worker virtual filesystem (`createBlockServiceWorker` / `registerBlockServiceWorker`) that maps clean URLs onto `site/v1` metablocks with live root updates, and a WASM Effector SPA router (`createRouter`).

The Surface registry and Infinity projection are host-independent TypeScript; React is one rendering adapter. Native runtime integration is not implemented. Application business logic and reducers currently execute in the host, across the WASM boundary.

## Build and test

From the repository root:

```sh
lang/Z/z build platform/converged/core/wasm
lang/Z/z build platform/converged/core/wasm test
bun test --preload ./lang/transplit/bun-z-plugin.mjs platform/converged/core/tests
```

Each demo's `bun run build` also builds the same module and copies `converged-core.wasm` into its static assets. Call `await initCore()` before creating events, stores or projections. Default loading uses `/converged-core.wasm`; alternate hosts can supply WASM bytes or a `Response` to `initCore`.

The browser Datasheets importer publishes the WASM asset to Mosaic with the other SPA assets. Reimport an existing Datasheets SPA after rebuilding so the gateway can serve it.
