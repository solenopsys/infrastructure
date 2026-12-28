"""Build x86-64 Routine images and publish immutable Buddy-compatible files."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile

PAGE = 4096
LIMIT = 1024 * 1024
HEADER = struct.Struct("<4sHHHHIIIIII92x")
IDENT = (b"ZRT1", 1, HEADER.size, 2, 1)  # version, header bytes, x86-64, memory ABI
MAX_IMAGE = (PAGE - HEADER.size) // 32 * LIMIT
ELF = struct.Struct("<16sHHIQQQIHHHHHH")
PHDR = struct.Struct("<IIQQQQQQ")
SHDR = struct.Struct("<IIQQQQIIQQ")
RELA = struct.Struct("<QQq")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def extract(elf):
    """Read the two program segments from routine.ld. Ignore linker tables."""
    ident, kind, machine, _, entry, ph, sh, _, _, ps, pn, ss, sn, _ = ELF.unpack_from(elf)
    require(ident[:6] == b"\x7fELF\x02\x01" and (kind, machine) == (3, 62), "expected x86-64 PIE")
    require(ps == PHDR.size and pn == 3 and ss == SHDR.size, "unexpected ELF layout")
    segments = [PHDR.unpack_from(elf, ph + i * ps) for i in range(pn)]
    image = bytearray()
    memory = 0
    for segment, flags in zip(segments, (5, 6, 4)):
        typ, bits, offset, address, _, size, capacity, alignment = segment
        require(typ == 1 and bits == flags and alignment <= PAGE, "invalid Routine segment")
        if flags == 4:
            break
        if flags == 5:
            require(address == 0 and entry < size, "invalid entry point")
            writable = (capacity + PAGE - 1) // PAGE * PAGE
        elif capacity:
            require(address == writable, "invalid data offset")
        if not capacity:
            continue
        require(size <= capacity and offset + size <= len(elf), "invalid file extent")
        memory = address + capacity
        require(memory <= 0xffffffff and address + size <= MAX_IMAGE, "Routine too large")
        if size:
            image.extend(bytes(address - len(image)))
            image.extend(elf[offset:offset + size])

    offsets = set()
    for i in range(sn):
        _, typ, _, _, pos, size, _, _, _, stride = SHDR.unpack_from(elf, sh + i * ss)
        require(typ not in (9, 19), "unsupported ELF relocation format")
        if typ != 4 or not size:
            continue
        require(stride == RELA.size and size % stride == 0 and pos + size <= len(elf), "invalid RELA")
        for loc, info, addend in RELA.iter_unpack(elf[pos:pos + size]):
            require(info == 8 and 0 <= addend <= memory, "expected local R_X86_64_RELATIVE")
            require(writable <= loc <= len(image) - 8 and loc % 8 == 0 and loc not in offsets,
                    "invalid relocation location")
            struct.pack_into("<Q", image, loc, addend)
            offsets.add(loc)
    return bytes(image), memory, entry, writable, sorted(offsets)


def block_size(length):
    require(0 < length <= LIMIT, "invalid Buddy payload length")
    return max(PAGE, 1 << (length - 1).bit_length())


def put(directory, payload):
    block = payload.ljust(block_size(len(payload)), b"\0")
    digest = hashlib.sha256(block).digest()
    path = directory / digest.hex()
    # Publish a complete file without overwriting any existing hash.
    with tempfile.NamedTemporaryFile(dir=directory.parent) as tmp:
        tmp.write(block)
        tmp.flush()
        try:
            os.link(tmp.name, path)
        except FileExistsError:
            require(not path.is_symlink() and path.read_bytes() == block, f"corrupt block {path.name}")
    return digest


def publish(out, name, image, memory, entry, writable, offsets):
    require(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_-]*", name), "invalid Routine name")
    require(0 < len(image) <= MAX_IMAGE and len(image) <= memory <= 0xffffffff, "invalid image size")
    require(0 <= entry < min(len(image), writable) and writable % PAGE == 0, "invalid image layout")
    count = (len(image) + LIMIT - 1) // LIMIT
    require(HEADER.size + 32 * count + 4 * len(offsets) <= PAGE, "Routine metadata exceeds 4 KiB")
    meta = bytearray(PAGE)
    HEADER.pack_into(meta, 0, *IDENT, entry, len(image), memory, writable, count, len(offsets))
    blocks = out / "blocks"
    roots = out / "roots"
    blocks.mkdir(parents=True, exist_ok=True)
    roots.mkdir(exist_ok=True)
    cursor = HEADER.size
    for start in range(0, len(image), LIMIT):
        meta[cursor:cursor + 32] = put(blocks, image[start:start + LIMIT])
        cursor += 32
    for location in offsets:
        struct.pack_into("<I", meta, cursor, location)
        cursor += 4
    root = put(blocks, bytes(meta)).hex()
    with tempfile.TemporaryDirectory(dir=out) as staging:
        ref = Path(staging) / name
        ref.write_text(root + "\n", encoding="ascii")
        ref.replace(roots / name)
    return root


def memory_library(compiler, flags, directory):
    # The native backend emits all compiler-rt functions in one text section.
    # Select the donor's memory primitives before compilation and link lazily.
    lib = Path(os.environ["ZIG_LIB_DIR"])
    source = (lib / "compiler_rt.nz").read_text()
    begin = source.index("comptime {\n    // Integer routines")
    end = source.index("\n}\n\nvar _fltused", begin)
    mem_start = '        _ = @import("compiler_rt/memcpy.nz");'
    if mem_start not in source:
        mem_start = '        _ = @import("compiler_rt/memcpy.zig");'
    mem_end = '        _ = @import("compiler_rt/ssp.nz");'
    if mem_end not in source:
        mem_end = '        _ = @import("compiler_rt/ssp.zig");'
    memory = source[source.index(mem_start, begin):
                    source.index(mem_end, begin)]
    (directory / "compiler_rt").symlink_to((lib / "compiler_rt").resolve())
    rt = directory / "compiler_rt.nz"
    rt.write_text(source[:begin] + "comptime {\n" + memory + source[end:])
    obj = directory / "memory.o"
    archive = directory / "memory.a"
    subprocess.run([compiler, "build-obj", rt, *flags, f"-femit-bin={obj}"], check=True)
    subprocess.run(["ar", "rcs", archive, obj], check=True)
    return archive


def build(compiler, source, out, name):
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        obj = Path(tmp) / "program.o"
        elf = Path(tmp) / "program.elf"
        flags = ["-target", "x86_64-freestanding", "-fsingle-threaded", "-fPIC",
                 "-OReleaseSmall", "-fno-llvm", "-fno-lld", "-fno-compiler-rt"]
        subprocess.run([compiler, "build-obj", source, *flags, f"-femit-bin={obj}"], check=True)
        memory = memory_library(compiler, flags, Path(tmp))
        subprocess.run(["ld", "-pie", "--gc-sections", "--no-dynamic-linker", "--no-undefined", "-T",
                        Path(__file__).with_suffix(".ld"), "-o", elf, obj, memory], check=True)
        return publish(out, name, *extract(elf.read_bytes()))


def read_image(blocks, root):
    """Verify the root and referenced blocks before returning a private image."""
    def read(key, size):
        require(re.fullmatch("[a-f0-9]{64}", key), "invalid hash")
        path = blocks / key
        require(not path.is_symlink() and path.stat().st_size == size, "invalid block size")
        data = path.read_bytes()
        require(len(data) == size and hashlib.sha256(data).hexdigest() == key, "block hash mismatch")
        return data

    meta = read(root, PAGE)
    fields = HEADER.unpack_from(meta)
    require(fields[:5] == IDENT and not any(meta[36:HEADER.size]), "unsupported Routine metadata")
    entry, size, memory, writable, count, nrel = fields[5:]
    require(0 < size <= memory and count == (size + LIMIT - 1) // LIMIT, "invalid block count")
    require(entry < min(writable, size) and writable % PAGE == 0, "invalid entry or data offset")
    end = HEADER.size + count * 32 + nrel * 4
    require(end <= PAGE and not any(meta[end:]), "invalid metadata length")
    cursor = HEADER.size
    image = bytearray()
    for _ in range(count):
        length = min(size - len(image), LIMIT)
        block = read(meta[cursor:cursor + 32].hex(), block_size(length))
        require(not any(block[length:]), "invalid padding")
        image.extend(block[:length])
        cursor += 32
    offsets = struct.unpack_from(f"<{nrel}I", meta, cursor)
    require(list(offsets) == sorted(set(offsets)), "unordered relocations")
    for loc in offsets:
        require(writable <= loc <= size - 8 and loc % 8 == 0, "invalid relocation")
        require(struct.unpack_from("<Q", image, loc)[0] <= memory, "invalid relocation target")
    return image, memory, entry, writable, offsets


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    compile_cmd = commands.add_parser("build")
    compile_cmd.add_argument("compiler")
    compile_cmd.add_argument("source")
    compile_cmd.add_argument("out", type=Path)
    compile_cmd.add_argument("name")
    verify = commands.add_parser("verify")
    verify.add_argument("blocks", type=Path)
    verify.add_argument("root")
    memlib = commands.add_parser("memlib")
    memlib.add_argument("compiler")
    memlib.add_argument("target")
    memlib.add_argument("out", type=Path)
    memlib.add_argument("--pic", action="store_true")
    args = parser.parse_args()
    try:
        if args.command == "build":
            print(build(args.compiler, args.source, args.out, args.name))
        elif args.command == "memlib":
            args.out.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=args.out.parent) as tmp:
                flags = ["-target", args.target, "-fsingle-threaded",
                         "-OReleaseSmall", "-fno-llvm", "-fno-lld", "-fno-compiler-rt"]
                if args.pic:
                    flags.append("-fPIC")
                archive = memory_library(args.compiler, flags, Path(tmp))
                Path(archive).replace(args.out)
        else:
            image, memory, entry, writable, offsets = read_image(args.blocks, args.root)
            print(f"{len(image)} bytes, {memory} bytes in memory, entry {entry}, "
                  f"{len(offsets)} relocations")
    except (ValueError, OSError, struct.error, subprocess.CalledProcessError) as error:
        parser.exit(1, f"routine: {error}\n")
