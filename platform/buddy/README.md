# buddy MVP

Embedded, single-file block store. Every `put` must receive exactly one complete
allocator-sized block: 4, 8, 16, 32, 64, 128, 256, 512 KiB, or 1 MiB. Partial
blocks are rejected. The SHA-256 is computed over the complete block and is the
key returned to the caller. The public Zig API is `Store` in `src/root.nz`:

```zig
var store = try buddy.Store.openFile(allocator, "/path/to/data.buddy", 64);
defer store.deinit();
const digest = try store.put(bytes);
const result = (try store.get(digest)) orelse return error.NotFound;
defer allocator.free(result);
try store.delete(digest);
try store.grow(16); // add 16 MiB
try store.flush();
```

The current implementation uses 4 KiB metadata pages, a Patricia tree routed by
SHA-256 bits, power-of-two buddy allocation from 4 KiB through 1 MiB, and Linux
`io_uring` for file reads and writes. `putMany` submits payloads directly from
the caller's slices and batches metadata writes; `getMany` reads directly into
caller-provided output slices. Opening an existing file walks the tree and
rebuilds the in-memory hash map and allocator state. There is no HTTP layer or
external index.

Run the MVP checks with `../../tools/Z/z build . test`, the random-block Python integration
test with `python3 -m unittest -v tests/test_blocks_integration.py`, and the
repeatable full-block benchmark with `zig run src/bench.nz -lc` (Zig 0.17).
To compare this embedded API against the preserved legacy HTTP binary on the
same pre-generated blocks, run `python3 tests/compare_bench.py`. The script
prints ops/s and MiB/s for put/get/delete and verifies every returned block.
It needs the legacy executable and its LMDBX shared libraries; options are
available with `--help`.

For a 4 KiB-only load test, run `python3 tests/bench_4k.py` (default 100 MiB,
25,600 blocks). It prepares random blocks before timing, measures put, one
batch `fsync`, and get with byte-for-byte validation, then removes its temporary
store. Calls go in-process through `ctypes` to `libbuddy_c.so`; this benchmark
does not use HTTP or sockets. It also profiles allocator, hashing, tree-page I/O, payload I/O, and
header writes, and samples Linux block-layer counters for the underlying device;
profiling is opt-in inside the Store and disabled by default.
`--mib` changes the payload size and `--optimize` selects the Zig build mode
(default `ReleaseFast`); pass `--no-profile` for the clean throughput control.

For a native Zig comparison between the embedded Store and plain sequential
file I/O, run `zig run src/bench_native.nz -O ReleaseFast -lc`. The executable
calls `Store.putMany/getMany` directly in the same Zig compilation unit: it does
not use Python, `ctypes`, or `libbuddy_c.so`. Both paths use `io_uring`, hash
25,600 pre-generated blocks as part of timed writes, and hash/verify them as
part of timed reads. Store payloads are borrowed directly from the input data;
read results go straight into caller-owned output memory.
Defaults are 400 MiB total and 16 KiB blocks; override with `--size-mib` and
`--block-kib` after `--`. It times `fsync` separately and includes it in the
durable-write rate. The Store phase closes after `flush`, reopens from the same
file, rebuilds its in-memory hash index, then reads and byte-verifies every
block. The output reports reopen/index-rebuild time and equivalent startup
throughput separately. Startup gathers tree references, reads up to 128 metadata
pages in one `io_uring` batch, then reads payloads in batches capped at 128
blocks / 4 MiB before hashing and validating them. Add `--profile` to split
startup time into metadata reads, payload reads, SHA-256, routing, and hashmap
insertion. File I/O is buffered; cache dropping is best-effort.

## Commit on Revolution

The sector backend writes new payloads and copies the changed path into free
pages. It flushes those writes, then publishes the new tree root in the
alternate sector and flushes again before acknowledging the operation.
There is no journal to replay. On open, Buddy selects the newest root with
a valid CRC and reserves only what is reachable from that tree. An interrupted
write can leave bytes on disk, but unreferenced space is free again.

The two root slots use separate 512-byte writes in the first page. The device
must honor flushes and preserve sectors outside the requested write. Existing
version 1 extents can be opened. Their first successful mutation commits a
version 2 root. A failed root write or final flush requires reopening the store
before serving more requests because either generation may have committed.

## MVP limits

- The file backend packs up to 240 branch nodes or 340 leaves per metadata
  page. The sector backend writes a new leaf page per insert and packs
  copied branch nodes into new pages. It releases a page when the last
  reachable node on it is replaced or deleted.
- A payload is limited to 1 MiB. The file wrapper grows in whole MiB
  increments. The Revolution device backend opens a dedicated aligned extent.
- Full SHA-256 values are rebuilt in RAM by hashing payloads on open. They are
  not stored on disk. Startup checks that each payload hash routes back to its
  leaf, but a changed payload whose new hash follows the same route cannot be
  distinguished from the original after restart. The on-disk format needs a
  persisted integrity value or a stronger recovery rule to remove that gap.
- The file backend uses the version 1 layout without crash atomicity.
  Metadata pages do not have checksums. Concurrent access is unsupported.
  On files, `putMany` and `getMany` batch work on one ring. Individual
  `put`/`getInto` calls still wait for their own I/O completion. File I/O uses
  buffered `io_uring`, not `O_DIRECT`; payloads are passed directly from/to
  caller-owned memory without an application staging copy.
