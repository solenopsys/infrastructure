# Datasheets

The TypeScript service runs in zRun. Behemoth indexes parts and maps each PDF SHA-256 to a `datasheet_meta` record. The React application, shared Converged WASM and PDF contents live in Mosaic. The Python utilities in `tools/` run on the host. Rebuild and reimport the SPA to publish `converged-core.wasm` alongside existing assets.

## Storage format

Every PDF, including a single-chunk file, has a separate canonical UTF-8 JSON block. The index value is `{"schema":"datasheet/v1","meta":"<SHA-256 of padded JSON>"}`. Reimport older catalogs to populate this entity. Existing LZ4 chunks with matching hashes can be reused.

The JSON contains `schema`, `type` (datasheet), `mime` (application/pdf), `filename` (archive basename), `codec` (lz4), `sha256` (original PDF), `raw_size`, `compressed_size` and ordered `blocks` (SHA-256 of each padded chunk, including repeats). Keys are sorted, with no insignificant whitespace. NUL padding rounds the JSON and each chunk to a Buddy class between 4 KiB and 1 MiB.

Each chunk holds two little-endian u32 lengths (compressed and original), a raw LZ4 block and zero padding. The input chunk limit is 960 KiB. The importer compresses before transport. The metadata stays readable during offline scans. Reads verify the metadata address, every chunk address, lengths and the reconstructed PDF digest.

## Running

Build the native gateway from the repository root. The host needs Python 3.10+, liblz4, Bun, the built zRun compiler and the SPA in `web/dist`.

### Single-node QEMU volume

Start a one-node Detonation cluster from the boot image with a persistent QEMU
VirtIO block volume (the local EBS analogue):

```sh
cd platform/detonation
DETONATION_QEMU_RAM_MIB=512 DETONATION_QEMU_DISK_MIB=2048 \
  zig build qemu-datasheets-node -Dvsr-kv=true
```

The launcher creates `rd/datasheets-tools/single-node-state/node-0.raw` from
`zig-out/detonation-kv.img` on first run and attaches that raw disk to QEMU.
Later starts reuse the same volume, so data survives guest restarts. The
management profile is written to `rd/datasheets-tools/single-node-state/management.json`.
Change the directory with `-Ddatasheets-node-dir=PATH`.

```sh
(cd rutines/quic-transport && zig build -Dhost-sockets=true -Doptimize=ReleaseFast gateway-ffi)
python3 demos/datasheets/tools/import_cluster.py --profile "$STATE/management.json" \
  --archive "$ARCHIVE" --catalog "$CATALOG" --max-pdfs 20 --replicas 1
python3 demos/datasheets/tools/run_cluster.py --state-dir "$STATE"
```

Use the top-level management profile of a running cluster. The HTTP gateway listens on loopback, starting at port 8081. The default catalog path is `rd/datasheets-tools/out/catalog.ndjson`. With multiple nodes each block follows Mosaic placement and replica acknowledgement. Single-node groups use `put_batch` with up to eight distinct blocks within the frame budget. Larger documents span groups. Search records are submitted after all block acknowledgements.

The binary NRPC methods are `put_raw` (replica byte and block), `put_batch` (count byte, one class byte per block, concatenated blocks) and `get_raw` (32-byte digest, raw response). All requests use the profile's authenticated connection. The host uses the generic `detonation_nrpc_batch` gateway export in place of the old PDF-specific FFI entry point.

## Verification

```sh
python3 -m unittest discover -s demos/datasheets/tools
python3 demos/datasheets/tools/scan_metadata.py "$STATE/node-0.raw"
```

Scan an offline image or snapshot. The scanner emits one JSON line per candidate, with its byte offset and padded digest. Physical scans can find stale or uncommitted pages. Check the live index for current reachability. Scan all replica images for complete cluster coverage.
