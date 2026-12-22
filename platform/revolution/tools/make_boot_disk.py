#!/usr/bin/env python3
"""Build an x86-64 or AArch64 EFI disk from the kernel and Buddy program blocks."""
import argparse
import ctypes
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

PAGE = 4096
SECTOR = 512
FAT_SIZE = 64 * 1024 * 1024
MAX_BLOCK = 1024 * 1024
MAX_RECORDS = 16
def elf_symbol(elf, name):
    section_offset, = struct.unpack_from("<Q", elf, 40)
    section_size, section_count = struct.unpack_from("<HH", elf, 58)
    for index in range(section_count):
        offset = section_offset + index * section_size
        kind = struct.unpack_from("<I", elf, offset + 4)[0]
        if kind != 2:  # SHT_SYMTAB
            continue
        table_offset, table_size = struct.unpack_from("<QQ", elf, offset + 24)
        string_index = struct.unpack_from("<I", elf, offset + 40)[0]
        string_header = section_offset + string_index * section_size
        string_offset, string_size = struct.unpack_from("<QQ", elf, string_header + 24)
        strings = elf[string_offset:string_offset + string_size]
        entry_size, = struct.unpack_from("<Q", elf, offset + 56)
        for position in range(table_offset, table_offset + table_size, entry_size):
            string_name, _, _, _, value, _ = struct.unpack_from("<IBBHQQ", elf, position)
            end = strings.find(b"\0", string_name)
            if strings[string_name:end].decode(errors="replace") == name:
                return value
    raise ValueError(f"kernel is missing symbol {name}")


def kernel_records(path):
    elf = path.read_bytes()
    machine = struct.unpack_from("<H", elf, 18)[0]
    if elf[:6] != b"\x7fELF\x02\x01" or machine not in (62, 183):
        raise ValueError("expected a little-endian x86-64 or AArch64 ELF64 kernel")
    entry, headers = struct.unpack_from("<QQ", elf, 24)
    kernel_base = 0x00100000 if machine == 62 else 0x40080000
    handoff = 0x04000000 if machine == 62 else 0x42800000
    if machine == 62:
        entry = elf_symbol(elf, "efi_kernel_entry")
    header_size, count = struct.unpack_from("<HH", elf, 54)
    segments = []
    for i in range(count):
        kind, _, offset, address, physical, size, memory_size, _ = struct.unpack_from(
            "<IIQQQQQQ", elf, headers + i * header_size
        )
        if kind == 1 and memory_size:
            if address != physical or size > memory_size or offset + size > len(elf):
                raise ValueError("invalid kernel load segment")
            segments.append((address, memory_size, elf[offset:offset + size]))
    segments.sort()
    end = kernel_base
    records = []
    for address, memory_size, data in segments:
        if address < end or address + memory_size > handoff:
            raise ValueError("kernel segments overlap or cross the boot handoff")
        end = address + memory_size
        for start in range(0, len(data), MAX_BLOCK):
            records.append((address + start, 1, data[start:start + MAX_BLOCK], 0, 0, 0))
    return entry, end, records


def write_buddy(library, container, root, kernel, owner, routines, disk_driver, network_driver, options):
    machine = struct.unpack_from("<H", kernel.read_bytes(), 18)[0]
    volume_offset = 1024 * 1024 if machine == 62 else 0
    lib = ctypes.CDLL(str(library.resolve()))
    lib.buddy_store_open.argtypes = [ctypes.c_char_p, ctypes.c_uint64, ctypes.POINTER(ctypes.c_void_p)]
    lib.buddy_store_put.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p]
    lib.buddy_store_flush.argtypes = [ctypes.c_void_p]
    lib.buddy_store_close.argtypes = [ctypes.c_void_p]
    lib.buddy_store_close.restype = None

    handle = ctypes.c_void_p()
    if lib.buddy_store_open(bytes(container), 32, ctypes.byref(handle)) != 0:
        raise RuntimeError("could not create the Buddy container")

    def put(data):
        if not 0 < len(data) <= MAX_BLOCK:
            raise ValueError("image data exceeds the Buddy block size")
        padded = data.ljust(1 << max(12, (len(data) - 1).bit_length()), b"\0")
        digest = ctypes.create_string_buffer(32)
        if lib.buddy_store_put(handle, padded, len(padded), digest) != 0:
            raise RuntimeError("could not write a Buddy block")
        return digest.raw

    try:
        entry, end, records = kernel_records(kernel)
        records.append((0, 2, owner.read_bytes(), 0, 0, 0))
        if disk_driver:
            records.append(((volume_offset + FAT_SIZE) // SECTOR, 4, disk_driver.read_bytes(), 0, 0, 0))
        if network_driver:
            records.append((0, 5, network_driver.read_bytes(), 0, 0, 0))
        for argument in routines:
            spec, separator, path = argument.partition("=")
            set_id = 0
            if separator:
                fields = [int(field) for field in spec.split(":")]
                if len(fields) == 3:
                    set_id, endpoint, flags = fields
                    if not set_id:
                        raise ValueError("explicit RutineSet ID must be nonzero")
                else:
                    endpoint, flags = fields
                if not 0 < endpoint <= 65535 or not 0 <= flags <= 7 or not 0 <= set_id <= 65535:
                    raise ValueError("invalid routine membership")
            else:
                endpoint, flags = 0, 0
            records.append((0, 3, Path(path if separator else spec).read_bytes(), endpoint, flags, set_id))
        if len(records) > MAX_RECORDS:
            raise ValueError("boot graph exceeds the manifest capacity")
        manifest = struct.pack("<8sQQII", b"RVBUDDY1", entry, end, len(records), options)
        for address, kind, data, endpoint, flags, set_id in records:
            manifest += struct.pack("<32sQIIHHHH", put(data), address, len(data), kind, endpoint, flags, set_id, 0)
        manifest = manifest.ljust(32 + 56 * MAX_RECORDS, b"\0")
        root.write_bytes(put(manifest))
        if lib.buddy_store_flush(handle) != 0:
            raise RuntimeError("could not flush the Buddy boot container")
    finally:
        lib.buddy_store_close(handle)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("library", "efi", "kernel", "owner", "output"):
        parser.add_argument(field, type=Path)
    parser.add_argument("routines", nargs="+", help="MCB paths, optionally prefixed with [set:]endpoint:flags=")
    parser.add_argument("--disk-driver", type=Path)
    parser.add_argument("--network-driver", type=Path)
    parser.add_argument("--data-mib", type=int)
    parser.add_argument("--heap-mib", type=int, default=0)
    parser.add_argument("--probe-storage", action="store_true")
    parser.add_argument("--probe-buddy", action="store_true")
    args = parser.parse_args()
    if not 0 <= args.heap_mib <= 255 or (args.heap_mib and not (args.network_driver or args.probe_buddy)):
        parser.error("--heap-mib must be 0–255 and requires --network-driver or --probe-buddy")
    if (args.probe_storage or args.probe_buddy) and not args.disk_driver:
        parser.error("storage probes require --disk-driver")
    options = (args.heap_mib << 8) | int(args.probe_storage) | (int(args.probe_buddy) << 1)

    with tempfile.TemporaryDirectory(prefix="revolution-boot-") as workspace:
        directory = Path(workspace)
        container = directory / "PROGRAMS.BDY"
        root = directory / "BOOTROOT.BIN"
        write_buddy(args.library, container, root, args.kernel, args.owner, args.routines, args.disk_driver, args.network_driver, options)
        image = directory / "revolution.img"
        machine = struct.unpack_from("<H", args.kernel.read_bytes(), 18)[0]
        volume_offset = 1024 * 1024 if machine == 62 else 0
        data_size = 0
        if args.disk_driver:
            data_size = PAGE if args.data_mib is None else args.data_mib * 1024 * 1024
        gpt_tail = 34 * SECTOR if machine == 62 else 0
        with image.open("wb") as file:
            file.truncate(volume_offset + FAT_SIZE + data_size + gpt_tail)
        if machine == 62:
            partition = subprocess.run(
                ["sfdisk", "--label", "gpt", "--unit", "S", str(image)],
                input=f"start={volume_offset // SECTOR}, size={FAT_SIZE // SECTOR}, type=U\n",
                text=True,
                capture_output=True,
            )
            if partition.returncode:
                raise RuntimeError(f"could not create the EFI System Partition: {partition.stderr}")
        volume = f"{image}@@{volume_offset}" if volume_offset else str(image)
        subprocess.run(["mformat", "-i", volume, "-F", "::"], check=True)
        subprocess.run(["mmd", "-i", volume, "::/EFI", "::/EFI/BOOT"], check=True)
        boot_name = "BOOTAA64.EFI" if machine == 183 else "BOOTX64.EFI"
        subprocess.run(["mcopy", "-i", volume, args.efi, f"::/EFI/BOOT/{boot_name}"], check=True)
        subprocess.run(["mcopy", "-i", volume, container, root, "::/"], check=True)
        with args.output.open("wb") as output, image.open("rb") as source:
            shutil.copyfileobj(source, output)


if __name__ == "__main__":
    main()
