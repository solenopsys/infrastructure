# Code demo

A minimal repository browser backed by a Detonation service. `service/code.ts` indexes commit metadata in a Behemoth SQL table. Each commit, directory tree, file manifest and file chunk is a content-addressed Mosaic block using the `tools/code` object shape. The HTTP gateway reads the SQL index over NRPC and verifies block and file digests when browsing.

## Run

Start a Detonation cluster with a management profile, build zRun and the gateway, and build the browser application:

```sh
(cd libs/zRun && zig build -Doptimize=ReleaseSmall)
(cd rutines/quic-transport && zig build -Dhost-sockets=true -Doptimize=ReleaseFast gateway-ffi)
(cd demos/code/web && bun install && bun run build)
python3 demos/code/tools/import_snapshot.py --profile /path/to/management.json \
  --source /path/to/source --repository demo --message 'Initial snapshot' --author 'Author'
python3 demos/code/tools/serve.py --profile /path/to/management.json
```

Open `http://127.0.0.1:8082`. The importer publishes the service and snapshots all regular files under the source directory (excluding `.git`, `.repo`, and symlinks); select a suitable source directory. It prints the commit hash. To add another snapshot, pass that hash with `--parent`. Blocks are published before the index row. The gateway runs locally and keeps cluster credentials on the host; the browser uses HTTP through the gateway.

This is a snapshot importer, not yet a bridge from Organic's local Ptah store. `--parent` is supplied by the caller, and there is no branch or HEAD index. The UI uses the common Converged WASM for state and CSS; it still reaches the cluster through the HTTP gateway, not the new WebTransport adapter. Binary files are displayed as replacement-decoded UTF-8; preview is limited to 4 MiB. Commit history is ordered by ascending timestamp. The SQL service supports one isolated index per service, with a page limit of 100 rows.
