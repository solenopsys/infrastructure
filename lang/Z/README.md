# Z

## Bootstrap and project builds

Use x86-64 Linux, Python 3 and a compatible Z compiler. From the repository
root, supply a seed on the first build. Keep a copy outside the cache.

```sh
Z_BOOTSTRAP=/path/to/zc lang/Z/z bootstrap
lang/Z/.zig-cache/host/zc version
lang/Z/z plan platform/revolution
lang/Z/z build platform/revolution test
lang/Z/z build platform/detonation kernel
```

Subsequent runs of `lang/Z/z bootstrap` rebuild the compiler after source
changes. Without `Z_BOOTSTRAP`, bootstrap looks for the current compiler in
`.zig-cache/host/zc`, then `zig-out/seed/zc` under Z, then `zc` on PATH.
It builds `main.nz` with the native backend and linker and tests the new
compiler before replacing the previous one. No C compiler, LLVM, LLD or
system libc is needed to build Z. The default library is [lib](lib).
Set `Z_LIB_DIR` to override it with a compatible Z library tree.

The driver translates `build.sz` to JavaScript for zRun and writes artifacts
to `zig-out/z/`. Project builds use sibling sources in `lang/zRun` and
`lang/transplit`. Set `ZRUN`, `ZRUN_COMPILE` and `ZTRANSPLIT` to supply
those executables separately. A host project that explicitly sets
`libc: true` still needs the system libraries it requests. Set `ZIG_LIBC`
to a libc installation descriptor to supply paths without invoking a C
compiler for discovery.

## Target-specific assembly

[examples/asm/main.nz](examples/asm/main.nz) selects one implementation
at compile time with a switch on `@import("builtin").cpu.arch`. Unselected
imports may target other architectures. Use a portable `.nz` implementation
when the CPU lacks a required extension or the target is WebAssembly.

```zig
//! arch: x86_64
pub fn increment(value: u64) u64 {
    return asm ("leaq 1(%%rdi), %%rax"
        : [result] "={rax}" (-> u64),
        : [value] "{rdi}" (value),
    );
}
```

Use `x86_64`, `aarch64` or `riscv64` in the first line. An optional second
line such as `//! features: avx2,bmi2` lists required CPU features. Z checks
the selected file against the build target. Each file defines functions
using ordinary Z signatures and calling conventions. Bodies contain only
`asm` statements or `return asm` expressions. Declare inputs, outputs and
clobbers explicitly. Assembly without outputs requires `volatile`.

The native backends parse and encode their own instructions. Their supported
mnemonics and constraints vary by target. Native assembly cannot be used
as zRun bytecode or WebAssembly. The separate KVM guest below uses a smaller
language and accepts only its arithmetic subset.

The runtime uses [divwide_x86_64.az](lib/compiler_rt/divwide_x86_64.az)
for wide division on x86-64 outside Windows. The quotient returns in RAX.
The function writes the remainder through its last argument and declares
the affected register, flags and memory. Other targets use the same
[portable division routine](lib/compiler_rt/udivmod.nz).

## Build scripts

Use `lang/Z/z plan <dir>` to inspect a project's modules and artifacts.
This minimal `build.sz` registers a test that runs on the host.

```
pub const package = {
    name: "example",
    version: "0.1.0",
    dependencies: {},
    paths: ["build.sz", "src"],
}

pub fn build(b) {
    b.test("unit", { root: "src/root.nz", target: b.target(), optimize: b.optimize() })
}
```

## Routine blocks

Use `b.routine("hw", { source: "programs/hw.nz" })` inside `build.sz`.
The source exports `microcore_entry` using the Revolution memory ABI.
This target uses GNU
`ar` and `ld` for x86-64 freestanding images.

```sh
lang/Z/z build platform/revolution routine
out=platform/revolution/zig-out/z
python3 lang/Z/host/linux/routine.py verify "$out/blocks" "$(cat "$out/roots/hw")"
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
lang/Z/z vm lang/Z/examples/price.nz 6 7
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
lang/Z/z emit aarch64 lang/Z/examples/price.nz > price.arm64.bin
lang/Z/z emit riscv64 lang/Z/examples/price.nz > price.rv64.bin
```

The guest lowers the AST to ZIR, checks types and produces AIR. A liveness
pass identifies shared results and unused computations before code generation.

Functions take two named `u64` arguments and end with one `u64` return.
Local `const` and `var` declarations accept an optional `u64` annotation.
Expressions support integer literals, parentheses and wrapping arithmetic
(`+%`, `-%`, `*%`). Mutable locals support `=`, `+%=`, `-%=` and `*%=`.
See [total.nz](examples/total.nz) and [shared.nz](examples/shared.nz).
Source is limited to 4096 bytes and expression depth to 64 nodes.

Run the built guest directly with the following commands.

```sh
lang/Z/z vm-build
lang/Z/zig-out/vm/host lang/Z/zig-out/vm/guest.elf lang/Z/examples/price.nz 6 7
```

## Runtime coverage

The native RISC-V64 backend requires
`-mcpu=generic_rv64+d+m+a+zicsr+v+zbb` for the freestanding tests.
Its runtime currently provides memory operations and checked 32-bit and
64-bit integer addition, subtraction and absolute value. The extended runtime
used on x86-64 and AArch64 includes wide integers and floating-point routines.

## Development

```sh
export ZIG_LIB_DIR="$PWD/lang/Z/.zig-cache/host/lib"
zc="$PWD/lang/Z/.zig-cache/host/zc"
"$zc" test lang/Z/root.nz -fno-llvm -fno-lld
"$zc" test lang/Z/native.nz -fno-llvm -fno-lld
"$zc" test lang/Z/lib/compiler_rt.nz -fno-llvm -fno-lld
lang/Z/host/linux/test.sh
python3 lang/Z/host/linux/test_targets.py  # optional, requires unicorn==2.1.4
python3 lang/Z/host/linux/test_routine.py  # optional, requires unicorn==2.1.4
"$zc" test lang/Z/examples/asm/main.nz -fno-llvm -fno-lld
python3 lang/Z/host/linux/test_az.py --with-driver  # requires unicorn==2.1.4 and pyelftools
```

Compiler and linker sources are adapted from [Zig 0.17.1](https://ziglang.org/download/0.17.1/zig-0.17.1.tar.xz)
under the [MIT License](LICENSE).
