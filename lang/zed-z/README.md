# Z for Zed

The extension provides highlighting, brackets, indentation and outlines for
Native Z (`.nz`), Assembly Z (`.az`), Script Z (`.sz`), UI Script Z (`.xz`)
and Contract Z (`.cz`).

## Local installation

Run these commands from the repository root with Node.js, npm and either
Zig or Clang with wasm-ld available.

```sh
npm ci --prefix lang/tree-sitter-z
lang/zed-z/install.sh
```

The installer generates the Assembly Z parser in a temporary directory,
builds all five WebAssembly grammars, and links the extension into the
local Zed installation. Rerun the installer after editing the grammar.

Open [x86_64.az](../Z/examples/asm/x86_64.az) to check the Assembly Z mode.
The grammar distinguishes the ISA and feature declarations, instructions,
registers, immediates and named operands. The Z compiler checks whether the
selected CPU supports the instructions.
