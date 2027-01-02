# Detonation

## Pinned KVM builds

Build from the repository root. Set `CLUSTER_ID_HEX` and `SIGNER_PUBLIC_KEY_HEX`
to 64 hex digits each. The second value is the cluster signer's Ed25519 public key.
Keep the private signing key outside the image.

```sh
lang/Z/z build tools/organic kvm
lang/Z/z build platform/detonation vm -Dcluster-pin="${CLUSTER_ID_HEX}${SIGNER_PUBLIC_KEY_HEX}"
```

Use the same kernel on every replica. A fresh Behemoth volume records the pin.
Reopening it with another pin or an unpinned kernel fails with `ClusterPinMismatch`.
Existing unpinned volumes also reject a pinned kernel. There is no in-place migration.

Pinned Gates offer NRPC only. HTTP/3, HTTP/1.1 and NODEHTTP are disabled.
Application RPCs require a challenge and a proof for an active grant.
The static token in `management.json` works only on development builds that omit
`-Dcluster-pin`. The mesh still uses test TLS credentials. Keep it isolated.

For three VMs, rebuild the Organic launcher together with the kernel. It provides
a public Ptah verification key per sender in the boot handoff. Each sender derives
separate signing keys for each destination from its own persistent node seed.
Missing keys stop multi-node startup. Protect the node directory, including the
seed files and handoffs. Replace previously exposed seeds before relying on them.

Run `lang/Z/z build platform/detonation test` and
`lang/Z/z build platform/detonation test-vsr-kv -Dvsr-kv=true` for host tests.

## Source layout

- `src/cluster/` contains the guest, replicated KV, Mosaic, configuration, cluster control and script services.
- `src/network/` contains the QUIC mesh, Gates and HTTP gateways.
- `src/membrane/` and `src/behemoth/` contain the Membrane integration and Behemoth guest probe.
- `src/runtime/` contains the local scenario and guest allocator.

## TypeScript services over WT

[Gates](src/network/gates.nz) forwards authenticated application calls to [the script routine](src/cluster/services/script_service.nz). The node looks up `/services/<name>` in replicated settings, loads the trusted bytecode block from local Buddy by SHA-256 and caches the decoded function. The disk image is independent of the application. Only trusted administrators should hold the management token. It authorizes code deployment as well as API calls.

From the infrastructure root, with a running three-node cluster, set PROFILE to its management.json path. The host uses the existing transplit binary in ../business/integration/native/libs/transplit/zig-out/bin, zrun-compile and Organic. Override the compiler paths with TRANSPLIT and ZRUN_COMPILER. Use --replicas 1 for a single node.

```sh
tools/organic/zig-out/z/organic node deploy-service "{\"profile\":\"$PROFILE\",\"name\":\"orders\",\"source\":\"platform/detonation/services/orders.sz\"}"
tools/organic/zig-out/z/organic node deploy-service "{\"profile\":\"$PROFILE\",\"name\":\"notes\",\"source\":\"platform/detonation/services/notes.sz\"}"
```

The deployment tool sends a padded 4096-byte bytecode block via mosaic.put and publishes its hash and byte length via config.set. Repeating the command with changed TypeScript updates subsequent calls. Keep a copy of the previous descriptor to roll back. The block must be present on the serving node.

See [orders.ts](services/orders.ts) and [notes.ts](services/notes.ts). A script reads `JSON.parse(__host(""))` and returns one JSON string with `reply`, `error`, or `query` plus optional `state`. After a successful query the same program receives phase=result, state and result. The [data routine](src/cluster/services/service_data.nz) supports insert, get and scan on JSON documents scoped by service and entity. Each insert commits separately. The current limit is eight queries and 250,000 VM instructions per request, with one active Gates stream. This is a trusted deployment environment.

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

## Gate and Expansion

In the three-node MEMB0001 configuration, guest 2 runs the ingress inside
Revolution. The native WT server accepts HTTP/3 on UDP 4434. Gate translates
requests into MCTR calls over the existing QUIC stream to Expansion on guest 3.
The worker on guest 1 announces and withdraws replicas. Only Gate listens for
external HTTP requests in this configuration.

- `GET /inventory/blocks/<cluster-id>` returns concatenated 32-byte block hashes.
- `GET /inventory/sources/<64-hex-digits>` returns little-endian u64 cluster IDs.

The HTTP endpoints return the first page (4096 bytes). To publish an additional
POST endpoint, map an exact path to a service in `Ingress.routes` and register
its handler in `ExpansionNode.services`. The request body and route name must fit
one MCTR payload. The default public routes cover inventory reads only.

The internal WT/QUIC path uses three Detonation guests. Run the local integration
test with QEMU AArch64 from this directory.

```sh
../../tools/Z/z build . test qemu-membrane-contour-test -Dquic-mesh=true
```

The worker registers its endpoint and announces public blocks. Gate checks the
test credential, cluster binding and rate limit, caches verified blocks and
forwards directory requests and explicitly allowed service calls to Expansion.
Expansion uses the scheduler's [public replica KV tree](../expansion/README.md#public-replica-inventory).
A worker can withdraw its own copy with `withdraw_block`.

An MCTR `service_call` carries an exact route name, optionally followed by a NUL
and a binary body. Gate permits one pending call per session and correlates the
reply by request ID. Register additional handlers on `ExpansionNode.services`
and allow the corresponding names on `GateNode.routes`.

- `inventory.sources` uses the frame hash and returns little-endian u64 cluster IDs.
- `inventory.blocks` uses the frame cluster ID and returns concatenated 32-byte hashes.

Both calls accept a four-byte little-endian row offset and return up to 4096
bytes in sorted order. Read the next page by increasing the offset by the
number of returned entries.

## Gate certificate routine

The build compiles [certificates.ts](services/certificates.ts) to zRun bytecode
and embeds it in the guest. This adaptation of `integration/bl/certificates`
advances one operation at a time. Gate serves the active HTTP-01 token on TCP
80 under `/.well-known/acme-challenge/` and clears it on completion, timeout or
failure. Poll delays use the Revolution clock.

For MEMB0001, `-Dgate-certificate` accepts a public JSON request with `domains`,
`email`, and optional `directoryUrl`, `accountKeyId`, `certificateName` and
`challenge` (http-01). Omit the option to disable the startup request.
The original default directory is Let's Encrypt production. Use an explicit
staging directory for integration tests. The request is embedded in the kernel.

The workflow calls `acme.directory`, `acme.account.ensure`, `acme.order.create`,
`acme.challenge.respond`, `acme.authorization.poll`, `acme.order.finalize`,
`acme.order.poll` and `acme.certificate.download` on Expansion.
`certificates.key.generateAndCreateCsr` returns a CSR and an opaque key handle.
`certificates.install` must activate the chain on Gate before acknowledging
`{"installed":true}`. Each RPC must fit the 4096-byte MCTR payload limit.

The QEMU topology uses fixture credentials, a scripted worker and an in-memory
Behemoth store. Its Expansion service registry lacks the ACME and certificate
backends. The zRun tests exercise issuance and failure with simulated replies.
The live WT listener currently uses the existing test certificate.
