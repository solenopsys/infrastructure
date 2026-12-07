# metagraph

Single Zig module implementing the Metadata Block format and the SCB filesystem schema.

```zig
const metagraph = @import("metagraph");

const root_hash = try metagraph.writeFsTree(allocator, metagraph.sinkFor(&store), entries);
var image = try metagraph.FsImage.load(allocator, source, root_hash);
```

Layout:

- `src/format.zig` — constants, `Edge`, `Header`, `Reference`, block sizing,
  SHA-256 and hex helpers.
- `src/block.zig` — `Block` validation, `Builder`, `BlockSink`, `BlockSource`.
- `src/fs.zig` — directory/file/symlink schema, `writeFsTree`, `FsImage`.
- `src/schemas/image/*.json` — dev schemas (snapshot, directory, file).
- `src/schema.zig` — dev-schema compiler: resolves `ref` paths, replaces them with sorted edge indices, and writes canonical JCS JSON.
- `src/root.zig` — public re-exports.

The build also installs `metagraph-schema`:

```sh
metagraph-schema src/schemas/image/snapshot.json
```

It writes every compiled schema block to `PTAH_BLOCK_SOCKET` and prints JSON
with one hash per schema. `METAGRAPH_META_SCHEMA_HASH` overrides the bootstrap
meta-schema hash. The CLI uses physical block hashes so the result is directly
addressable in the current Ptah/BuddyBlocks store; `schema.Options.hash_mode` can
select logical used-size hashes for the normalization contract.

Run tests:

```sh
zig build test
```
