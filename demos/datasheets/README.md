# Datasheets Search Demo (Detonation Application)

Pure Detonation application with zero system/OS code:

- `service/datasheets.ts`: TypeScript service compiled via `transplit` + `zrun-compile` to `ZRUNBC01` bytecode and executed in `zRun` against Behemoth (`parts` + `manifests` entities).
- `web/`: Static React SPA (no SSR) stored in BuddyBlocks and served directly from the 3-node Detonation cluster.
- `manifest.json`: Application deployment manifest.

Import/export and cluster launcher utilities live in `rd/datasheets-tools/` (not part of the app).
