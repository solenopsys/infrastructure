"""Build, read and execute Routine blocks with Unicorn 2.1.4."""
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

from unicorn import Uc, UC_ARCH_X86, UC_MODE_64, UC_PROT_READ, UC_PROT_WRITE, UC_PROT_EXEC
from unicorn import x86_const as x86

import routine

ROOT = Path(__file__).resolve().parents[2]
REV = ROOT.parents[1] / "platform/revolution"


def compile_project(project):
    subprocess.run([ROOT / "z", "build", project, "routine"], check=True)
    return project / "zig-out/z"


def execute(out, name, base):
    key = (out / "roots" / name).read_text().strip()
    image, memory, entry, writable, offsets = routine.read_image(out / "blocks", key)
    for loc in offsets:
        addend, = struct.unpack_from("<Q", image, loc)
        struct.pack_into("<Q", image, loc, base + addend)
    cpu = Uc(UC_ARCH_X86, UC_MODE_64)
    cpu.mem_map(base, (memory + 4095) & ~4095, UC_PROT_READ | UC_PROT_WRITE)
    cpu.mem_write(base, bytes(image))
    cpu.mem_protect(base, writable, UC_PROT_READ | UC_PROT_EXEC)
    buf, stop = 0x10000000, 0x20000000
    cpu.mem_map(buf, 8192, UC_PROT_READ | UC_PROT_WRITE)
    cpu.mem_write(buf, b"\x11")
    cpu.mem_write(buf + 8184, struct.pack("<Q", stop))
    cpu.reg_write(x86.UC_X86_REG_RSP, buf + 8184)
    cpu.reg_write(x86.UC_X86_REG_RDI, buf)
    cpu.reg_write(x86.UC_X86_REG_RSI, 4096)
    cpu.emu_start(base + entry, stop, count=10000)
    if cpu.reg_read(x86.UC_X86_REG_RIP) != stop:
        raise AssertionError("Routine did not return")
    return bytes(cpu.mem_read(buf, cpu.reg_read(x86.UC_X86_REG_RAX)))


class RoutineTests(unittest.TestCase):
    def test_revolution(self):
        out = compile_project(REV)
        for base in [0x10000, 0x800000]:
            self.assertEqual(execute(out, "hw", base), b"Hello from native hw!\r\n")
            self.assertEqual(execute(out, "relocation-probe", base), b"MCB2 RELOC PASS")
            self.assertEqual(execute(out, "disk-boot-probe", base),
                             b"[disk-routine] Second Buddy program started\r\n")

    def test_large_image(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory)
            (project / "build.sz").write_text(
                'pub const package = { name: "big", version: "0.1.0", dependencies: {}, '
                'paths: ["build.sz", "main.nz", "data.bin"] }\n'
                'pub fn build(b) { b.routine("big", { source: "main.nz" }) }\n'
            )
            (project / "data.bin").write_bytes(bytes(range(256)) * 4096 + bytes(reversed(range(256))))
            (project / "main.nz").write_text("""
const data = @embedFile("data.bin");
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < 2) return 0;
    const index = @as(usize, memory[0]);
    memory[0] = data[index];
    memory[1] = data[index + 1048576];
    return 2;
}
""")
            out = compile_project(project)
            root = (out / "roots/big").read_text().strip()
            meta = (out / "blocks" / root).read_bytes()
            self.assertEqual(len(meta), 4096)
            self.assertEqual(struct.unpack_from("<I", meta, 28)[0], 2)
            first = out / "blocks" / meta[128:160].hex()
            self.assertEqual(first.stat().st_size, 1048576)
            self.assertEqual(execute(out, "big", 0x10000), bytes([17, 238]))
            before = {f.name: f.stat().st_ino for f in (out / "blocks").iterdir()}
            compile_project(project)
            self.assertEqual(before, {f.name: f.stat().st_ino for f in (out / "blocks").iterdir()})
            self.assertEqual(root, (out / "roots/big").read_text().strip())
            original = first.read_bytes()
            first.write_bytes(bytes(1048576))
            with self.assertRaisesRegex(ValueError, "hash mismatch"):
                routine.read_image(out / "blocks", root)
            with self.assertRaisesRegex(ValueError, "corrupt block"):
                routine.put(out / "blocks", original)


if __name__ == "__main__":
    unittest.main()
