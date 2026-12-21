# Detonation

The `-Dvsr-kv=true` guest is being switched to the experimental `vsr-core`.
Its disk format is different: disks created by the old VSR are rejected, and
there is no data migration yet. The new guest has not passed the three-node
QEMU failover test; use it only on disposable disks while integration is in progress.

A single-node prototype of services built on Revolution, including bootstrap, monitoring, routing, and block placement.

Run `zig build test` for host tests or `zig build qemu-test` for the QEMU integration test. The latter requires `qemu-system-aarch64`.

## Cluster monitoring API

Run manually from `platform/detonation`:

```sh
DETONATION_QEMU_RAM_MIB=256 DETONATION_QEMU_MANAGEMENT_PORT=4434 \
  zig build qemu-management -Dvsr-kv=true -Dmanagement-dir="$HOME/.local/state/detonation"
```

The persistent test environment accepts 256 to 512 MiB per VM, defaulting to 256 MiB. WT listens on loopback only. If no port is specified, the environment selects a free port. To test another local address, set `DETONATION_QEMU_MANAGEMENT_ADDRESS=127.0.0.2`. The current gateway uses a test certificate and supports one client, so external access requires additional work.

`management.json` contains the port, ALPN, CA path, and token for the `auth` field in an NRPC call. The file is accessible to the current user and is removed when the environment stops. To restart, specify the same directory. The three `node-*.raw` disks and `node-*.bin` configurations are retained, and the token remains unchanged. A second launch using the same directory is rejected while the first is active.

```sh
zig build qemu-persistent-test -Dvsr-kv=true -Dmanagement-test=true
```

The test starts a cluster with 256 MiB per VM, writes a block with two replicas, stops the environment, and restarts it with 512 MiB using the same disks. It then checks the token, SHA-256, and block contents.

The `zig-out/detonation-kv.img` template is 160 MiB. On the first launch, three persistent `node-*.raw` files are created from it, one per node. By default, the launcher expands them to 512 MiB with a sparse tail. Set a different size with `DETONATION_QEMU_DISK_MIB`. On restart, existing files are only expanded. The first 160 MiB contain the boot partition, service areas, and the old Mosaic area. Buddy opens all space after the first 160 MiB, rounded down to a whole MiB. Blocks in the old area can be read by their hashes.

`Gates` accepts NRPC over WT/QUIC on port 4434 with ALPN `solenopsys-rpc/1`. The first method, `cluster.snapshot`, is read-only. It returns JSON in the existing `Envelope/Frame`, so an Organic client can call it through `nrpc.call` with `service: "cluster"`, `method: "snapshot"`, `args: []`, and `auth`.

Each node sends a snapshot to the other nodes over WT approximately once per second. Monitor returns registered `RutineSet` instances, their observed state, the desired state of the Ptah set, the vCPU count, KV arena size and usage, state area size, operation number, and handler execution counters. `handler_ns` measures time inside the handler during `sample_interval_ns`, including time spent waiting for I/O within the call. It does not measure utilization across all guest vCPUs. The arena and state area fields describe resources allocated to KV, not the node's entire RAM and disk.

Reports are stored in each Monitor's memory. Age is calculated using the recipient's clock. After four seconds without a report, an entry is marked `stale` and retains its last known state. A node without a report is marked `unknown`. The `totals` summary includes only nodes with fresh reports. Metrics do not participate in the VSR quorum.

```sh
zig build qemu-management-test -Dvsr-kv=true -Dmanagement-test=true
```

The check uses a host NRPC client using the same protocol as Organic and a loopback-bound UDP proxy for QEMU virtual Ethernet. The test certificate is suitable only for this environment. The test checks rejection of an invalid token, reports from three nodes, a running Ptah set, and the `stale` status after one node stops.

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

## Testing through the Organic CLI

From the infrastructure root with the `libs/zRun` submodule initialized and transplit available:

```sh
(cd libs/zRun && zig build -Doptimize=small)
(cd tools/organic && zig build -Doptimize=small)
(cd platform/detonation && zig build boot-kv-disk -Dvsr-kv=true)
python3 platform/detonation/tools/qemu_organic_test.py
```

The test creates temporary disks and a zRun command for Organic's built-in `nrpc.call` plugin. It deploys both TypeScript services, replaces the notes bytecode live, verifies data after reboot and checks three fresh reports, rejection of an invalid token, writing a 4096-byte block to two nodes, placement, and reading before and after a restart. While the gateway closes the previous connection, a new connection may receive QUIC CONNECTION_REFUSED. The test retries such connections after a delay. It runs over loopback and does not require a public address.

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

```sh
zig build qemu-mosaic-test -Dvsr-kv=true -Dmanagement-test=true
```

The test checks that reads and writes are rejected with an invalid token, reading after a node failure, and replica repair. After stopping the entire cluster, it starts three nodes on the original disks and checks the placement, SHA-256, and contents of the previously written block.

The normal build uses a 512 KiB CPU0 stack. The negative test runs the same scenario with 256 KiB and passes only if it detects corruption of the stack guard area.

```sh
zig build qemu-stack-guard-test -Dvsr-kv=true -Dmanagement-test=true -Dqemu-boot-stack-kib=256
```

### VM memory and idle CPU

By default, the environment allocates 256 MiB of RAM and 4 vCPUs to each AArch64 VM. `DETONATION_QEMU_RAM_MIB` allows testing a smaller amount with the same image. With the current image and AAVMF, the cluster passed the Mosaic test at 193 MiB per VM, including writing, node failure, and a full restart. At 192 MiB, UEFI returned `OutOfResources`. The current image reserves 64 MiB: 8 MiB for Buddy and the remaining 56 MiB for VSR and KV.

To measure CPU usage on Linux, set `DETONATION_QEMU_IDLE_SECONDS` before running the Mosaic test. It measures CPU time across all threads of each QEMU process after all three nodes are ready and before the first client request. One host core represents 100%. The budget includes background cluster messages. If a threshold is set, the test fails if the average for any VM over the window exceeds it.

```sh
DETONATION_QEMU_RAM_MIB=256 DETONATION_QEMU_IDLE_SECONDS=60 \
DETONATION_QEMU_IDLE_MAX_PERCENT=1 \
zig build qemu-mosaic-test -Dvsr-kv=true -Dmanagement-test=true
```

The Revolution network loop on AArch64 waits for a virtual timer between polls when there is no traffic. The idle polling interval is 10 ms. On x86-64 with QEMU TCG, usage before the change was approximately 100% of a core per VM. After the change it was 5.75–5.95% over 40 seconds at 256 MiB and 5.90–6.03% over 60 seconds at 193 MiB. Checking the 1% threshold remains part of acceptance on the target host.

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

```sh
zig build qemu-config-test -Dvsr-kv=true -Dmanagement-test=true
```

## Single QEMU node and HW page

From `platform/detonation`:

```sh
zig build qemu-node -Dvsr-kv=true -Dhttp-port=8080 -Dnode-dir=zig-out/node
```

Open `http://127.0.0.1:8080/hw`. QEMU forwards TCP to guest port 80. Revolution boots the Detonation node from a Buddy disk. Detonation starts a native HW routine that reads HTML from a Buddy block and serves HTTP inside the guest. The node configuration is persisted on its disk.

`qemu-node-wt` starts the same single-node mode with WT/NRPC. In Organic, the page is available through `nrpc.call` with `service: "hw"`, `method: "get"`, `args: []`, and the token from `management.json`. The response contains the 4096-byte Buddy block in Base64, its SHA-256, and the HTML length.

```sh
zig build qemu-http-hw-test -Dvsr-kv=true
zig build qemu-hw-test -Dvsr-kv=true -Dmanagement-test=true
```
