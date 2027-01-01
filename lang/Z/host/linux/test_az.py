"""Exercise .nz -> .az calls on freestanding targets. Requires unicorn and pyelftools."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from elftools.elf.elffile import ELFFile
import unicorn as uc

from test_targets import ROOT, TARGETS, STACK, STOP

ZC = Path(os.environ.get("ZC", ROOT / ".zig-cache/host/zc")).resolve()
ENV = dict(os.environ, ZIG_LIB_DIR=str(ROOT / "lib"),
           ZIG_GLOBAL_CACHE_DIR=str(ROOT / ".zig-cache/host/global"))


def build(source, target, output, *, entry=None, reject=None):
    command = [ZC, "build-exe" if entry else "build-obj", "-fno-llvm", "-fno-lld",
               "-OReleaseSmall", "-target", target + "-freestanding", f"-femit-bin={output}"]
    if target == "riscv64":
        command.append("-mcpu=generic_rv64+d+m+a+zicsr+v+zbb")
    if entry:
        command.append("-fentry=" + entry)
        if entry == "check":
            command.append("-fno-compiler-rt")
    command.append(source)
    result = subprocess.run(command, cwd=ROOT, env=ENV, capture_output=True, text=True)
    if reject:
        assert result.returncode == 1 and reject in result.stderr, (command, result.stderr)
    elif result.returncode:
        raise RuntimeError(f"{command}: {result.stderr}")


def execute(image, target, value):
    arch, mode, first, _, result, sp, pc, link = TARGETS[target]
    cpu = uc.Uc(arch, mode)
    cpu.mem_map(STOP, STACK - STOP + 4096)
    with image.open("rb") as stream:
        elf = ELFFile(stream)
        assert not any(s["p_type"] in ("PT_INTERP", "PT_DYNAMIC") for s in elf.iter_segments())
        segments = [s for s in elf.iter_segments() if s["p_type"] == "PT_LOAD" and s["p_memsz"]]
        start = min(s["p_vaddr"] for s in segments) & ~4095
        end = max(s["p_vaddr"] + s["p_memsz"] for s in segments)
        cpu.mem_map(start, (end - start + 4095) & ~4095)
        for s in segments:
            if s["p_filesz"]:
                cpu.mem_write(s["p_vaddr"], s.data())
        entry = elf["e_entry"]
    cpu.reg_write(first, value)
    if link is None:
        cpu.reg_write(sp, STACK - 8)
        cpu.mem_write(STACK - 8, STOP.to_bytes(8, "little"))
    else:
        cpu.reg_write(sp, STACK)
        cpu.reg_write(link, STOP)
    cpu.emu_start(entry, STOP, count=4096)
    assert cpu.reg_read(pc) == STOP and cpu.reg_read(sp) == STACK, target
    return cpu.reg_read(result)


def main():
    with TemporaryDirectory() as tmp:
        directory = Path(tmp)
        image = directory / "probe"
        source = directory / "probe.az"
        caller = directory / "caller.nz"
        caller.write_text('export fn probe() void { @import("probe.az").run(); }\n')
        runtime = directory / "absolute.nz"
        runtime.write_text(
            'extern fn __absvdi2(x: i64) i64;\n'
            'extern fn memcpy(dst: *i64, src: *const i64, len: usize) *i64;\n'
            'export fn absolute(x: i64) i64 {\n'
            '    const result = __absvdi2(x);\n'
            '    var copy: i64 = 0;\n'
            '    _ = memcpy(&copy, &result, @sizeOf(i64));\n'
            '    return copy;\n'
            '}\n'
        )
        branch = directory / "branch.nz"
        branch.write_text('export fn check(x: u64) u64 { if (x == 0) return 10; return 20; }\n')
        for target in TARGETS:
            build("examples/asm/main.nz", target, image, entry="increment")
            for value in (0, 41, 2**64 - 1):
                assert execute(image, target, value) == (value + 1) % 2**64
            build(branch, target, image, entry="check")
            assert execute(image, target, 0) == 10
            assert execute(image, target, 1) == 20
            build(runtime, target, image, entry="absolute")
            for value in (-42, 0, 123):
                assert execute(image, target, value % 2**64) == abs(value)
            print(f"{target}: .nz -> .az ABI, __absvdi2 and memcpy passed")

        build("examples/asm/main.nz", "wasm32", image)
        body = 'pub fn run() void { asm volatile ("nop"); }\n'
        header = "//! arch: x86_64\n"
        source.write_text(header + body)
        if "--with-driver" in sys.argv:
            (directory / "build.sz").write_text(
                'pub const package = { name: "az-test", version: "0.1.0", dependencies: {}, '
                'paths: ["build.sz", "probe.az"] }\n'
                'pub fn build(b) { b.zbc("bad", { source: "probe.az" }) }\n'
            )
            result = subprocess.run([ROOT / "z", "build", directory, "zbc"], cwd=ROOT,
                                    capture_output=True, text=True)
            assert result.returncode == 1 and "unavailable for zRun" in result.stderr, result.stderr
            print("zRun rejected native assembly")
        build(source, "x86_64", image)
        build(caller, "x86_64", image)
        build(caller, "aarch64", image, reject="architecture does not match")
        build(source, "aarch64", image, reject="architecture does not match")
        build(caller, "wasm32", image, reject="unavailable on this target")
        source.write_text(header + "//! features: not_a_cpu_feature\n" + body)
        build(caller, "x86_64", image, reject="unknown .az CPU feature")
        source.write_text(header + "//! features: avx512f\n" + body)
        build(caller, "x86_64", image, reject="lacks a required .az CPU feature")
        for instruction, error in [
            ('"unknown_opcode"', "invalid mnemonic"),
            ('"addq %%rax, %%bad"', "invalid register"),
            ('"nop" :: [x] "{bogus}" (@as(u64, 1))', "invalid register constraint"),
        ]:
            source.write_text(header + body.replace('"nop"', instruction))
            build(caller, "x86_64", image, reject=error)
        source.write_text(header + 'pub fn run() void { asm volatile ("nop" :: '
                          '[a] "{rdi}" (@as(u64, 1)), [b] "{rdi}" (@as(u64, 2))); }\n')
        build(caller, "x86_64", image, reject="duplicate input register")
        source.write_text(header + "pub fn run() void { return; }\n")
        build(caller, "x86_64", image, reject="expected return asm")
        source.write_text(body)
        build(caller, "x86_64", image, reject="expected .az header")
        # The general input may not be allocated to the subsequent fixed input.
        source.write_text(header + 'pub fn run() u64 { return asm ("leaq (%%rdx), %%rax\\n'
                          'addq %[v], %%rax" : [_] "={rax}" (-> u64) : [v] "r" (@as(u64, 5)), '
                          '[_] "{rdx}" (@as(u64, 2)) : .{ .cc = true }); }\n')
        caller.write_text('export fn probe() u64 { return @import("probe.az").run(); }\n')
        build(caller, "x86_64", image, entry="probe")
        assert execute(image, "x86_64", 0) == 7
        caller.write_text("export fn probe() void { _ = @cImport({}); }\n")
        build(caller, "x86_64", image, reject="invalid builtin function")
        for args, message in [
            (["cc"], "unknown command"),
            (["translate-c"], "unknown command"),
            (["build-obj", "unused.c"], "unsupported source"),
            (["build-obj", "unused.cpp"], "unsupported source"),
            (["build-obj", "-ofmt=c", "root.nz"], "C output is unsupported"),
        ]:
            result = subprocess.run([ZC, *args], cwd=ROOT, env=ENV, capture_output=True, text=True)
            assert result.returncode == 1 and message in result.stderr, (args, result.stderr)
        print("Wasm fallback and rejection cases passed")


if __name__ == "__main__":
    main()
