# Tube

Tube is a small media feed built on Converged, Revolution and Detonation. The Behemoth SQL index holds the title, type, size and block references; media, thumbnails and metadata are Buddy blocks in Mosaic. The UI uses the shared Converged core and Infinity.

## Upload and playback

Choose an MP4 or WebM video, or a JPEG, PNG, WebP or GIF image, enter a title and upload it. The browser must support decoding the selected media: it generates a JPEG thumbnail locally, including a video frame for a video. A Web Worker reads the original file as a stream and uploads it in 1 MiB blocks; the final block is padded to a supported Buddy block size. Video and image bytes are already encoded, so Tube does not add a stream compression layer. This allows a byte range to be read without decompressing the preceding file.

The worker stores the JPEG thumbnail separately, followed by a JSON metadata block containing the ordered media block hashes, their meaningful byte lengths, MIME type, file size, thumbnail reference and video duration. Once the blocks exist, the gateway validates them and publishes the Behemoth entry. An interrupted upload can leave unreferenced blocks.

The browser's native video player requests the media through HTTP, including byte ranges when it needs them. The gateway maps each requested range to the corresponding blocks and streams their bytes from Mosaic. How far ahead to request is determined by the browser; Tube does not transcode video or provide adaptive streaming. Images use the same block-backed media endpoint.

## Run

From the repository root, with Zig 0.17, Bun, Python 3 and a running Detonation node:

```sh
(cd libs/zRun && zig build -Doptimize=ReleaseSmall)
(cd rutines/quic-transport && zig build -Dhost-sockets=true -Doptimize=ReleaseFast gateway-ffi)
(cd demos/tube/web && bun install && bun run build)
python3 demos/tube/tools/install.py --profile /path/to/management.json
python3 demos/tube/tools/serve.py --profile /path/to/management.json --port 8084
```

Open `http://127.0.0.1:8084`. The installer publishes the service and SPA assets and creates the SQL schema. Both commands accept `--replicas`. The browser uses a local HTTP gateway, which connects to the cluster over authenticated NRPC/QUIC; the management profile remains on the gateway.

## Current limits

- Playback depends on the browser's supported codecs; media is stored as uploaded and is not converted.
- Metadata must fit in one 1 MiB Buddy block, which limits the number of media blocks per file.
- Closing the page stops an upload. Resume, block garbage collection and a user permission model are not implemented.
- This is a local demo gateway. It does not yet use WebTransport directly from the browser.

## Verify

```sh
python3 -m unittest discover -s demos/tube/tests
python3 demos/tube/tests/verify_cluster.py
```

The second command boots an isolated temporary x86 KVM node, checks upload and a range crossing a block boundary, restarts the node and verifies the data again. It requires QEMU and `/dev/kvm`.
