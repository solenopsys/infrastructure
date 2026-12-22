# Detonation

The `-Dvsr-kv=true` guest is being switched to the experimental `vsr-core`.
Its disk format is different: disks created by the old VSR are rejected, and
there is no data migration yet. The local Python QEMU launcher and integration
test harness have been removed. The cluster image can still be built, but this
repository no longer has a local command to launch and operate that cluster.

A single-node prototype of services built on Revolution, including bootstrap, monitoring, routing, and block placement.

Run `zig build test` for host tests or `zig build qemu-test` for the QEMU integration test. The latter requires `qemu-system-aarch64`.

## TypeScript services over WT

[Gates](src/gates.zig) forwards authenticated application calls to [the script routine](src/script_service.zig). The node looks up `/services/<name>` in replicated settings, loads the trusted bytecode block from local Buddy by SHA-256 and caches the decoded function. The disk image is independent of the application. Only trusted administrators should hold the management token. It authorizes code deployment as well as API calls.

From the infrastructure root, with a running three-node cluster, set PROFILE to its management.json path. The host uses the existing transplit binary in ../business/integration/native/libs/transplit/zig-out/bin, zrun-compile and Organic. Override the compiler paths with TRANSPLIT and ZRUN_COMPILER. Use --replicas 1 for a single node.

```sh
python3 platform/detonation/tools/deploy_service.py "$PROFILE" orders platform/detonation/services/orders.ts
python3 platform/detonation/tools/deploy_service.py "$PROFILE" notes platform/detonation/services/notes.ts
```

The deployment tool sends a padded 4096-byte bytecode block via mosaic.put and publishes its hash and byte length via config.set. Repeating the command with changed TypeScript updates subsequent calls. Keep a copy of the previous descriptor to roll back. The block must be present on the serving node.

See [orders.ts](services/orders.ts) and [notes.ts](services/notes.ts). A script reads `JSON.parse(__host(""))` and returns one JSON string with `reply`, `error`, or `query` plus optional `state`. After a successful query the same program receives phase=result, state and result. The [data routine](src/service_data.zig) supports insert, get and scan on JSON documents scoped by service and entity. Each insert commits separately. The current limit is eight queries and 250,000 VM instructions per request, with one active Gates stream. This is a trusted deployment environment.

| Service | Method | JSON args |
|---|---|---|
| orders | create | `[{"id":"o-42","operationId":"op-71","status":"new"}]` |
| orders | get | `[{"id":"o-42"}]` |
| orders | list | `[{"offset":0,"limit":10,"status":"new"}]` |
| notes | save | `[{"id":"a","text":"first"}]` |
| notes | pair | `[{"id":"a"},"b"]` |

## Mosaic blocks

The Organic client uses the same WT address, CA, and token as for `cluster.snapshot`. Pass `service: "mosaic"` and an array of strings in `args` to `nrpc.call`. To wait for a response when a replica is unavailable, set `NRPC_TIMEOUT_MS=12000` for Organic.

| Method | Arguments | Result |
| --- | --- | --- |
| `put` | A block of exactly 4096 bytes in standard Base64 and a replica count as a string from `"1"` to `"3"` | SHA-256, requested replica count, and list of nodes |
| `get` | Block SHA-256 in hex | SHA-256 and the original block in Base64 in the `data` field |
| `stat` | Block SHA-256 in hex | Confirmed placement, number of nodes with a fresh Monitor report, and the `degraded` flag |
| `repair` | Block SHA-256 in hex | Restores the requested number of copies from an intact replica and updates placement if a free, available node exists |

Mosaic runs on each node as `RutineSet` 25. Incoming messages between nodes pass through the command ring and Revolution shared blocks. The Buddy routine in Revolution stores local blocks. Buddy commands and VSR and Behemoth sector commands pass through one Owner to one VirtIO routine. Buddy stores blocks in its own format with an allocator and SHA-256 tree. A node acknowledges a copy after checking SHA-256 and flushing the data to disk. VSR publishes placement in the Behemoth hash tree under `mosaic/<raw SHA-256>` when all required nodes have acknowledged the write. Repeating `put` with the same replica count is idempotent. A request with a different count returns `replica_conflict`. Reads verify the hash of the received data and can fall back to another recorded copy.

`repair` runs on request. Replacing a node requires an intact copy, enough available nodes, and a VSR quorum. `stat` uses the freshness of Monitor reports to estimate availability. `get` and `repair` verify the data. Old and unregistered copies remain in the disk area until garbage collection is implemented.

## Detonation configuration graph

The named key `config/root/<object>` points to the SHA-256 of the root node. Each object field and array element has a separate node under the key `config/node/<raw SHA-256>`. An object contains field names and references, an array contains ordered references, and a scalar stores a JSON value. Identical values can refer to the same key. The order of fields in the original JSON does not change the object hash.

Ptah stores an assignment under `config/root/ptah/<node>`, where the final byte indicates the node index. The `node`, `rutineSet`, and `running` fields are read through separate references. One VSR command publishes all nodes and the root reference in a single Behemoth snapshot. When reading an old disk, Ptah accepts the previous assignment record until it has a graph root.

### Settings tree through Organic

Pass `service: "config"`, `method`, `args`, and the `auth` token from the same Gates profile to `nrpc.call`. The path is a JSON Pointer. An empty path `""` refers to the root, while `~1` and `~0` represent `/` and `~` in a field name.

| Method | Example `args` | Response |
| --- | --- | --- |
| `get` | `["/services/api/port"]` | `8443` |
| `get` | `["/services/api"]` | Service subtree |
| `get` | `[""]` | Entire settings tree |
| `set` | `["/services/api/port", 8443]` | `{"revision": 7}` after the VSR commit |

`set` replaces the value at the path, creates missing objects, and preserves sibling fields. An element of an existing array can be replaced by index. `null` is stored as an ordinary value. Reading a missing path returns `not_found`. An invalid path returns `invalid_arguments`. If a write requires traversing a scalar, going beyond array bounds, or exceeding the tree limit, the API returns `update_rejected`.

Changes are evaluated against the current tree in VSR log order. Reads pass through a VSR barrier. This is the `config/root/settings` settings tree. Ptah's internal assignments are stored under separate roots. The current tree limit is 128 values and 12 KiB of compact JSON.
