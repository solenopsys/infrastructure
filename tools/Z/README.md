# Z

## Project builds

Run from the repository root on x86-64 Linux with Python 3, a C compiler
and the external `lib/` directory from [Zig 0.17.1](https://ziglang.org/download/0.17.1/zig-0.17.1.tar.xz).
Z looks in `rd/zig/lib` by default. Set `Z_LIB_DIR` to use another location.

```sh
tools/Z/z plan platform/revolution
tools/Z/z build platform/revolution test
tools/Z/z build platform/behemoth test
tools/Z/z build platform/buddy
tools/Z/z build libs/zRun
```

The first run builds a single-threaded host compiler. It reads `.nz` files
directly. The frontend, Sema, AIR, Zcu and Compilation live in this tree.
`codegen/` contains the x86-64, AArch64, RISC-V64 and WebAssembly backends.
`link/` contains the ELF and WebAssembly linkers. LLVM and LLD are disabled.
Run `tools/Z/z bootstrap` after changing the compiler sources.

The driver translates `build.sz` to JavaScript for zRun and writes artifacts
to `zig-out/z/`. Append `exe`, `lib`, `routine` or `test` to select jobs. Set `ZRUN`
to override the runtime built from `libs/zRun/src/main.nz`.

## Standalone bootstrap

From a copy of this directory, point Z at the library tree containing
`std/`, `compiler_rt.zig` and `compiler/`. Keep this setting for subsequent runs.

```sh
export Z_LIB_DIR=/path/to/zig-0.17.1/lib
./z bootstrap
./.zig-cache/host/zc version
```

`bootstrap.c` uses the bundled `stage1/zig1.wasm` seed and C tools to
compile `main.zig`. The `libs/` directory holds compiler build rules for
runtime libraries for Linux and WASI. Z accepts Linux, freestanding and WASI
targets. Project builds also use `driver.zig` and require
`ZRUN` to point to a zRun executable when the sibling sources are absent.

## Build scripts

Each platform project has one `build.sz`. The package object holds the name,
version, fingerprint, dependencies and included paths. Run `z plan <dir>`
to inspect the package and default jobs as JSON. Fingerprints stay strings
in JSON to preserve all 64 bits.

```zig
const package = .{
    .name = .example,
    .version = "0.1.0",
    .dependencies = .{ .buddy = .{ .path = "../buddy" } },
    .paths = .{ "build.sz", "src" },
};

fn build() void {
    tests("unit", "src/root.nz", false);
}
```

Define `fn build() void` with constants, string concatenation (`++`), and
calls to `executable`, `staticLib`, `sharedLib`, or `tests`. Each call takes an artifact
name, a project-relative source path, and a boolean to link libc.

Projects with a `const native = struct { ... };` section can use
`graph("test")` to select a default step. Additional steps and options
pass through to the local compiler, e.g. `z build platform/revolution --help`.
The Linux adapter exposes the package and native rules to the donor build
runner in a temporary directory under the Z cache. Native steps install
to the project's `zig-out/`.

## Routine blocks

Use `routine("hw", "programs/hw.nz");` inside `build.sz`. The source exports
`microcore_entry` using the Revolution memory ABI. This target uses GNU
`ar` and `ld` for x86-64 freestanding images.

```sh
tools/Z/z build platform/revolution routine
out=platform/revolution/zig-out/z
python3 tools/Z/host/linux/routine.py verify "$out/blocks" "$(cat "$out/roots/hw")"
```

Upload the files in `blocks/` directly to Buddy. Each filename is the
lowercase SHA-256 of the exact stored bytes, including zero padding.
`roots/<name>` contains the hex hash of a 4 KiB metadata block. Publishing
a new root preserves previously stored blocks.

The experimental ZRT1 format uses little-endian integers. Its 128-byte
header contains the magic, then four u16 fields (version, header size,
architecture, ABI) and six u32 fields (entry offset, image length, memory
length, writable offset, block count, relocation count). Reserved bytes
are zero. Ordered 32-byte image hashes follow, then u32 relocation offsets.
Both tables must fit in the metadata block.

Image blocks hold the linked program bytes, with no embedded container
headers. Each full block is 1 MiB. The last block rounds up to the next
Buddy size class, starting at 4 KiB. Trim to image length, zero the remaining
memory and add the load address to each referenced u64 in private memory.
The current Revolution kernel still loads MCB images. The ZRT1 tests use
a separate emulator.

## Native compiler in KVM

The separate freestanding guest uses the compact semantic analysis, AIR
and emitters in `vm/`. It requires access to `/dev/kvm`.

```sh
tools/Z/z vm tools/Z/examples/price.nz 6 7
# 47
```

The host builds a freestanding compiler with LLVM and LLD disabled. The Linux
adapter loads it into a 32 MiB VM. The guest parses one function, generates
machine code, then returns control to the host. With `z vm`, the same vCPU
runs the generated x86-64 code. No OS or Zig executable runs inside the VM.

Use `z emit` to write a raw function body to stdout. Targets are `x86_64`
(System V), `aarch64` (AAPCS64) and `riscv64` (RV64IM). The compiler VM
runs on x86-64 for all targets.

```sh
tools/Z/z emit aarch64 tools/Z/examples/price.nz > price.arm64.bin
tools/Z/z emit riscv64 tools/Z/examples/price.nz > price.rv64.bin
```

The guest lowers the AST to ZIR, checks types and produces AIR. A liveness
pass identifies shared results and unused computations before code generation.

Functions take two named `u64` arguments and end with one `u64` return.
Local `const` and `var` declarations accept an optional `u64` annotation.
Expressions support integer literals, parentheses and wrapping arithmetic
(`+%`, `-%`, `*%`). Mutable locals support `=`, `+%=`, `-%=` and `*%=`.
See [total.nz](examples/total.nz) and [shared.nz](examples/shared.nz).
Source is limited to 4096 bytes and expression depth to 64 nodes.

To reuse a built guest without invoking the build toolchain:

```sh
tools/Z/z vm-build
tools/Z/zig-out/vm/host tools/Z/zig-out/vm/guest.elf tools/Z/examples/price.nz 6 7
```

## Development

```sh
export ZIG_LIB_DIR="$PWD/tools/Z/.zig-cache/host/lib"
zc="$PWD/tools/Z/.zig-cache/host/zc"
"$zc" test tools/Z/root.zig -fno-llvm -fno-lld
"$zc" test tools/Z/native.zig -fno-llvm -fno-lld
tools/Z/host/linux/test.sh
python3 tools/Z/host/linux/test_targets.py  # optional, requires unicorn==2.1.4
python3 tools/Z/host/linux/test_routine.py  # optional, requires unicorn==2.1.4
"$zc" test tools/Z/script.zig -fno-llvm -fno-lld
```

Compiler and linker sources are adapted from [Zig 0.17.1](https://ziglang.org/download/0.17.1/zig-0.17.1.tar.xz)
under the [MIT License](LICENSE).
