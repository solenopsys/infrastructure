# CODE

CODE is a content-addressed source repository stored in BuddyBlocks. By
default it writes through Ptah's local Unix socket
(`PTAH_BLOCK_SOCKET`, default `/run/ptah/blocks.sock`), the same local store
used by SCB. An explicit `http(s)://` URL selects a Mosaic HTTP block service
instead.

CODE writes file chunks, file manifests, directory trees, and commit objects as
blocks. The SHA-256 hash of the root commit block is the repository key. Keep
or share that hash to open the same snapshot elsewhere.

`add` builds a tree from the current HEAD plus staged changes and writes a
commit-like block with `"status":"staged"`. `.repo/state.json` stores the hash
of that block in `staged`. `commit` reads the staged block, writes a new block
with `"status":"committed"`, updates `head`, and clears `staged`. This keeps
both roots (`head` and `staged`) available for garbage collection; blocks are
never written without a reachable staged or committed root. After writing a
staged or committed root, CODE calls Ptah's `set_reference` with object types
`code-staged` and `code` plus the logical byte size, so the local store can
list code roots alongside `image` roots from SCB.

Each payload is zero padded to a BuddyBlocks class from 4 KiB through 1 MiB. File
chunks are at most 1 MiB, with the final one or two chunks balanced using the
packing strategy from `scb-layerstore`. Object links keep the logical byte
length so padding is removed when reading.

## Organic plugin and core

The reusable core is `src/root.zig` (`store`, `chunk`, `service`). Repository
operations are service functions in `src/service.zig`; the standalone CLI in
`src/main.zig` and the Organic plugin in `src/plugin.zig` are thin wrappers over
those functions.

```sh
zig build
```

`zig build` installs the `code` CLI, `libcode.so` for Organic, and the static
core library. The Organic plugin methods are `init`, `add`, `remove`, `status`,
`commit`, `log`, `verify`, `checkout`/`pull`, and `reset`.

Source object schemas are in `integration/schemas/code/`:
`snapshot.json`, `commit.json`, `tree.json`, and `file.json`. Compile them into
Ptah blocks with:

```sh
o scheme upload integration/schemas/code/snapshot.json
```

## Create and commit

```sh
code init
code add README.md src/main.zig
code status
code commit -m "Initial import"
```

`code init` with no argument uses `PTAH_BLOCK_SOCKET` or the default local
Ptah socket. Repositories created by older versions with the old implicit
Mosaic URL (`http://127.0.0.1:8089/mosaic/blocks`) also use the local socket
now. Pass an explicit `http(s)://...` URL to use Mosaic; in that case writes
require `MOSAIC_KEY` (at least 16 characters). The key is read from the
environment and is not saved in `.repo`. The commit command prints the root
hash in `sha256:<hex>` form.

## Open the snapshot on another machine

The other machine needs access to the same Mosaic block service and the root
hash printed by `commit`:

```sh
export MOSAIC_KEY='at-least-16-characters'
code init http://mosaic.example/mosaic/blocks
code verify sha256:<root-hash>
code pull sha256:<root-hash>
```

`verify` reads the commit history, trees, manifests, and chunks by their hashes.
`pull` restores the files from that immutable object graph (`checkout` is an
alias). CODE writes blocks to Mosaic as files are staged and commits are
created, so sharing the printed root hash is enough when both machines use the
same Mosaic block service. No root pointer or repository metadata is written
to Mosaic; the root hash identifies the snapshot.

## Commands

- `code init [STORE_URL_OR_SOCKET]`
- `code add <file-or-dir...>` stages file contents in blocks; directories are added recursively
- `code rm <path...>` stages tracked file deletion
- `code status` displays the current root and staged paths
- `code commit -m <message>` writes a tree and commit block, then updates the
  local root hash in `.repo/state.json`
- `code log` walks parent commit blocks
- `code verify <ROOT_HASH>` checks that all blocks reachable from a root exist
  and match their hashes
- `code pull <ROOT_HASH>` restores the snapshot identified by a root hash
- `code checkout <ROOT_HASH>` restores a snapshot by its root hash
- `code reset` clears staged changes
