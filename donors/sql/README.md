# SQL for Microcore

This directory contains SQL components used by Microcore, including a tokenizer, a page service, and a single-threaded SQLite engine. The neighboring `revolution` project consumes it as a local Zig dependency.

## Build and test

Zig 0.17.0 is required. Run these commands from the neighboring `revolution` directory:

```sh
zig build sql-blocks           # Build the lexer and page-service MCBs
zig build sql-engine-mcb       # Build the SQLite engine MCB
zig build sql-ipc-demo         # Run the tokenizer IPC demonstration
zig build sql-engine-smoke     # Run the SQLite engine host smoke test
zig build qemu-sql-pages-test  # Test the engine and page service in QEMU
```

The QEMU test also requires QEMU and a supported Microcore target. Built MCBs are installed under `revolution/zig-out/blocks/`.

## Components

- **`sql-lexer`** tokenizes SQL requests received through Microcore IPC.
- **`sql-pages`** provides page transport using buddy-memory and virtio-blk.
- **`sql-engine`** runs the SQLite amalgamation as a single-threaded engine. Its C sources are in `vendor/amalg`.

The engine currently uses an in-memory database and transfers a serialized database image through the page service. SQLite does not yet use that service as its own pager; WAL, multi-file storage, and crash recovery are not implemented. The remaining directories contain Zig-port sources and are not yet independent MCBs.
