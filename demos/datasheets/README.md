# Datasheets

The TypeScript service runs in zRun. Behemoth indexes parts and maps each PDF SHA-256 to a `datasheet_meta` record. The React application, shared Converged WASM and PDF contents live in Mosaic.

## Storage format

Every PDF, including a single-chunk file, has a separate canonical UTF-8 JSON block. The index value is `{"schema":"datasheet/v1","meta":"<SHA-256 of padded JSON>"}`. Reimport older catalogs to populate this entity. Existing LZ4 chunks with matching hashes can be reused.

The JSON contains `schema`, `type` (datasheet), `mime` (application/pdf), `filename` (archive basename), `codec` (lz4), `sha256` (original PDF), `raw_size`, `compressed_size` and ordered `blocks` (SHA-256 of each padded chunk, including repeats). Keys are sorted, with no insignificant whitespace. NUL padding rounds the JSON and each chunk to a Buddy class between 4 KiB and 1 MiB.

Each chunk holds two little-endian u32 lengths (compressed and original), a raw LZ4 block and zero padding. The input chunk limit is 960 KiB. The importer compresses before transport. The metadata stays readable during offline scans. Reads verify the metadata address, every chunk address, lengths and the reconstructed PDF digest.

## Running (native WT + HTTP/3 directly from the VM)

The Detonation guest serves the Datasheets SPA, cluster status, zRun search service, and LZ4-compressed PDFs directly over its built-in WT HTTP/3 server (`ALPN: h3`) on the same UDP ingress port as NRPC (`ALPN: solenopsys-rpc/1`) — no host HTTP proxy or Python scripts are needed.

### 1. Start a Detonation KVM node

```sh
cd platform/detonation
../../tools/Z/z build . qemu-node-kvm -Dkvm-x86=true -Dvsr-kv=true \
  -Dnode-dir=/tmp/detonation-datasheets -Dwt-port=4434
```

This starts the native Zig `detonation-kvm` launcher and `eth-bridge`, boots the Detonation VM on QEMU KVM microvm, writes `/tmp/detonation-datasheets/management.json`, and exposes WT (NRPC + HTTP/3) on `https://127.0.0.1:4434/`.

### 2. Import the zRun service, SPA assets, and PDFs

```sh
bun --loader .sz:ts demos/datasheets/tools/import.sz \
  --profile /tmp/detonation-datasheets/management.json \
  --max-pdfs 20 --replicas 1
```

### 3. Open directly from the VM over HTTP/3

In Chromium (using the built-in test certificate SPKI):

```sh
chromium \
  --enable-quic --quic-version=h3 \
  --origin-to-force-quic-on=127.0.0.1:4434 \
  --ignore-certificate-errors-spki-list=TM70r45gfPPoDNIRdQOa4oBMBQxUl5hMEUEo87W2KzA= \
  https://127.0.0.1:4434/
```

Or verify with `curl`:

```sh
curl --http3-only -k https://127.0.0.1:4434/
curl --http3-only -k https://127.0.0.1:4434/api/cluster
curl --http3-only -k "https://127.0.0.1:4434/api/search?q=A700&mode=prefix&limit=5"
```
