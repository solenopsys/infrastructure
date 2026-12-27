"""Execute raw Z output with Unicorn 2.1.4 on all three target architectures."""
from pathlib import Path
import subprocess
import tempfile

import unicorn as uc
from unicorn import arm64_const as arm, riscv_const as rv, x86_const as x86

ROOT = Path(__file__).resolve().parents[2]
BASE, STOP, STACK = 0x10000, 0x20000, 0x40000
TARGETS = {
    "x86_64": (uc.UC_ARCH_X86, uc.UC_MODE_64, x86.UC_X86_REG_RDI, x86.UC_X86_REG_RSI,
               x86.UC_X86_REG_RAX, x86.UC_X86_REG_RSP, x86.UC_X86_REG_RIP, None),
    "aarch64": (uc.UC_ARCH_ARM64, uc.UC_MODE_ARM, arm.UC_ARM64_REG_X0, arm.UC_ARM64_REG_X1,
                arm.UC_ARM64_REG_X0, arm.UC_ARM64_REG_SP, arm.UC_ARM64_REG_PC, arm.UC_ARM64_REG_LR),
    "riscv64": (uc.UC_ARCH_RISCV, uc.UC_MODE_RISCV64, rv.UC_RISCV_REG_A0, rv.UC_RISCV_REG_A1,
                rv.UC_RISCV_REG_A0, rv.UC_RISCV_REG_SP, rv.UC_RISCV_REG_PC, rv.UC_RISCV_REG_RA),
}
CASES = [
    ("x *% y +% 5", 6, 7, 47),
    ("x -% (y -% x)", 7, 3, 11),
    ("(x +% y) *% (x -% y)", 10, 3, 91),
    ("x +% 1", 2**64 - 1, 0, 0),
    ("x *% y", 2, 2**63 + 1, 2),
    ("0xffffffffffffffff -% y", 0, 1, 2**64 - 2),
    ("0x8000000012345678", 0, 0, 0x8000000012345678),
    ("2048 -% (2047 +% x)", 2, 0, 2**64 - 1),
]


BODIES = [(f"return {expr};", x, y, expected) for expr, x, y, expected in CASES] + [
    ("var a: u64 = x; const prev: u64 = a; a = y; return prev -% a;", 12, 5, 7),
    ("var a = x; a *%= y; a -%= 5; return a;", 6, 7, 37),
    ("var a: u64 = 0; a +%= x; a +%= y; return a;", 2**64 - 1, 2, 1),
    ("var a = x +% y; a = x; return a;", 4, 6, 4),
    ("const a = x +% y; return a *% a;", 4, 5, 81),
    ("const a = x +% 1; const b = a *% y; return b -% (a +% b);", 6, 3, 2**64 - 7),
    ("const a = 0xffffffffffffffff +% 2; return a +% y;", 0, 9, 10),
]


def execute(target, code, x, y):
    arch, mode, first, second, result, sp, pc, link = TARGETS[target]
    cpu = uc.Uc(arch, mode)
    cpu.mem_map(BASE, 0x40000)
    cpu.mem_write(BASE, code)
    cpu.reg_write(first, x)
    cpu.reg_write(second, y)
    if link is None:
        cpu.reg_write(sp, STACK - 8)
        cpu.mem_write(STACK - 8, STOP.to_bytes(8, "little"))
    else:
        cpu.reg_write(sp, STACK)
        cpu.reg_write(link, STOP)
    cpu.emu_start(BASE, STOP, count=4096)
    assert cpu.reg_read(pc) == STOP and cpu.reg_read(sp) == STACK, target
    return cpu.reg_read(result)


def main():
    subprocess.run(["./z", "vm-build"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory() as directory:
        source = Path(directory) / "case.nz"
        for target in TARGETS:
            for body, x, y, expected in BODIES:
                source.write_text(f"fn f(x: u64, y: u64) u64 {{ {body} }}\n")
                code = subprocess.check_output(
                    ["zig-out/vm/host", "zig-out/vm/guest.elf", "--emit", target, source],
                    cwd=ROOT,
                )
                actual = execute(target, code, x, y)
                assert actual == expected, (target, body, actual, expected)
            print(f"{target} passed {len(BODIES)} cases")


if __name__ == "__main__":
    main()
