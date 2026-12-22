# Datasheets

The TypeScript service runs in zRun. Behemoth indexes parts and maps each PDF SHA-256 to a `datasheet_meta` record. The React application, shared Converged WASM and PDF contents live in Mosaic.

## Storage format

Every PDF, including a single-chunk file, has a separate canonical UTF-8 JSON block. The index value is `{"schema":"datasheet/v1","meta":"<SHA-256 of padded JSON>"}`. Reimport older catalogs to populate this entity. Existing LZ4 chunks with matching hashes can be reused.

The JSON contains `schema`, `type` (datasheet), `mime` (application/pdf), `filename` (archive basename), `codec` (lz4), `sha256` (original PDF), `raw_size`, `compressed_size` and ordered `blocks` (SHA-256 of each padded chunk, including repeats). Keys are sorted, with no insignificant whitespace. NUL padding rounds the JSON and each chunk to a Buddy class between 4 KiB and 1 MiB.

Each chunk holds two little-endian u32 lengths (compressed and original), a raw LZ4 block and zero padding. The input chunk limit is 960 KiB. The importer compresses before transport. The metadata stays readable during offline scans. Reads verify the metadata address, every chunk address, lengths and the reconstructed PDF digest.

## Runtime status

The host-side Python import, QEMU launch and HTTP serving tools have been removed. The Detonation guest does not yet serve the Datasheets SPA and API, so this project currently has no browser launch path.
