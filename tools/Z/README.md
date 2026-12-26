# Z

## Native compiler in KVM

On x86-64 Linux with access to `/dev/kvm`, Zig 0.17.0 and a C compiler,
run from the repository root.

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

The initial subset accepts two named `u64` arguments, a `u64` return value,
integer literals, parentheses and wrapping operators `+%`, `-%`, `*%`.
Source is limited to 4096 bytes and expression depth to 64 nodes.

To reuse a built guest without invoking the build toolchain:

```sh
tools/Z/z vm-build
tools/Z/zig-out/vm/host tools/Z/zig-out/vm/guest.elf tools/Z/examples/price.nz 6 7
```

## Project builds

Z builds Linux host executables, libraries, and tests from a Script Z build file.
It parses `build.sz`, emits JavaScript for zRun, resolves local source imports,
and invokes Zig for native type checking, code generation, and linking.

```sh
tools/Z/z build libs/zRun
tools/Z/z build platform/buddy
```

Each command runs the project's `build.sz` and writes to `zig-out/z/`.
Append `exe`, `lib`, or `test` to run only matching jobs. Native Z files
(`.nz`) currently use Zig syntax. Z translates local imports to `.zig` and
copies embedded data into the generated tree.

The launcher uses `libs/zRun/zig-out/z/zrun` when available. On a clean
checkout it first builds a bootstrap runtime from `src/main.nz`. Set `ZRUN`
to an executable path to override the runtime.

## Build scripts

Define `fn build() void` with constants, string concatenation (`++`), and
calls to `executable`, `staticLib`, `sharedLib`, or `tests`. Each call takes an artifact
name, a project-relative source path, and a boolean to link libc.

## Development

```sh
zig test tools/Z/native.zig -fno-llvm -fno-lld
tools/Z/host/linux/test.sh
python3 tools/Z/host/linux/test_targets.py  # optional, requires unicorn==2.1.4
zig test tools/Z/script.zig
zig fmt --check tools/Z/*.zig
```

The tokenizer, parser, AST, and instruction encoders are adapted from [Zig 0.17.1](https://ziglang.org/download/0.17.1/zig-0.17.1.tar.xz)
under the [MIT License](LICENSE).
