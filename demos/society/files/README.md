# Files

Files is a small Drive-like demo on Converged, Revolution and Detonation. File bytes and JSON metadata are content-addressed BuddyBlocks in Mosaic; directory listings are indexed in a Behemoth SQL table. The common Converged WASM and Infinity component power the UI.

## Upload and storage

The browser reads each selected file incrementally in a Web Worker, compresses the **whole file as one streaming Deflate stream**, then cuts the compressed bytes into blocks. Full blocks are exactly 1 MiB; the final buffered tail is split into progressively smaller powers of two. The last fragment, if shorter than 4 KiB, is zero-padded to a 4 KiB block. SHA-256 addresses include padding. Fragments are submitted as they are produced, with at most three files uploading concurrently.

Each file has a separate UTF-8 JSON metadata block:

```json
{"schema":"files/file-v1","name":"example.txt","mime":"text/plain","size":123,"codec":"deflate","compressed_size":80,"blocks":[{"hash":"<sha256 of padded Buddy block>","bytes":80}]}
```

`blocks` is ordered and may contain repeated hashes. `bytes` records the meaningful compressed bytes in that block before zero padding. Folder metadata is `{"schema":"files/folder-v1","name":"..."}`; the SQL index stores each entry's ID, parent ID, name, kind, metadata hash, size, MIME and creation time. Folder children are looked up by parent in the index.

The browser publishes data blocks, then the metadata block, then the index entry. The gateway checks addresses, padding and presence of all referenced blocks before accepting a file entry. Download reads blocks in order, verifies their hashes, strips padding, and streams them through Deflate decompression; the reconstructed size is checked. The Transfers panel reports verified compressed bytes, completed blocks and the saving stage, and allows cancellation while reading. When the browser supports the save-file picker, bytes are streamed to the chosen file and the panel confirms after the writable closes. If the picker is unavailable, the download is assembled as a Blob, started through the browser and kept available as a link until dismissed.

## Run on an existing cluster

From the repository root, with Zig 0.17, Bun, Python 3 and a running Detonation node:

```sh
(cd libs/zRun && zig build -Doptimize=ReleaseSmall)
(cd rutines/quic-transport && zig build -Dhost-sockets=true -Doptimize=ReleaseFast gateway-ffi)
(cd demos/files/web && bun install && bun run build)
python3 demos/files/tools/install.py --profile /path/to/management.json
python3 demos/files/tools/serve.py --profile /path/to/management.json --port 8083
```

Open `http://127.0.0.1:8083`. The installer publishes the service and compressed SPA assets to Mosaic, registers the service and creates the Behemoth schema. `--replicas` selects the requested block replicas on both commands. The browser currently uses a local HTTP gateway; the gateway connects to the cluster over authenticated NRPC/QUIC. The browser does not receive the management profile.

Select files or a folder, or drop files on the page. The folder picker preserves file paths; browser folder selection does not report empty directories. The UI also supports creating a folder, navigation, progress, cancel/retry, download and deleting an entry. Only empty folders can be deleted. A transfer is published as a file only after the index accepts its metadata.

## Current limits

- Metadata must fit in one Buddy block (1 MiB); very large files with too many fragments are rejected after block upload. A future metadata tree can remove this limit.
- Closing the page stops workers; retries restart the file. Pause and resume across browser restarts are not implemented.
- Removing a file removes its index entry, not shared content blocks. Garbage collection and reference accounting are not implemented, so incomplete uploads and deletions can leave unreferenced blocks.
- The current local gateway is a demo, without a user permission model. Folder creation and deletion are not coordinated as a multi-user transaction.
- Without the browser save-file picker, downloads use memory for a Blob. Browser support for `CompressionStream('deflate')` and `DecompressionStream('deflate')` is required.

## Verify

```sh
bun test --loader .sz:ts ./demos/files/web/tests/*.test.sz
python3 -m unittest discover -s demos/files/tests
python3 demos/files/tests/verify_cluster.py
```

The last command boots a separate temporary x86 KVM node, uploads an incompressible file, restarts the node and verifies recovery. It needs QEMU and `/dev/kvm`.
