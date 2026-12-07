#!/usr/bin/env python3
"""Pack a supported ELF into a relocatable Microcore MCB1 block."""

import struct
import sys
from pathlib import Path


HEADER = struct.Struct("<4sHHHHIIIII")
MAGIC = b"MCB1"
VERSION = 1
RELOCATABLE_VERSION = 2
ARCH_AARCH64 = 1
ARCH_X86_64 = 2
ARCH_RISCV64 = 3
ABI_MEMORY_V1 = 1
MAX_IMAGE_SIZE = 16 * 1024 * 1024
RELOCATABLE_HEADER_SIZE = 4096
R_AARCH64_RELATIVE = 1027
R_AARCH64_ABS64 = 257
R_AARCH64_GLOB_DAT = 1025
R_AARCH64_JUMP_SLOT = 1026
R_X86_64_RELATIVE = 8
R_RISCV_RELATIVE = 3


def fail(message):
    raise SystemExit(f"pack_mcb: {message}")


def pack(source: Path) -> bytes:
    data = source.read_bytes()
    if len(data) < 64:
        fail("input is too short to be an ELF64 file")

    elf = struct.unpack_from("<16sHHIQQQIHHHHHH", data)
    ident, elf_type, machine = elf[:3]
    if ident[:4] != b"\x7fELF" or ident[4:6] != b"\x02\x01":
        fail("expected a little-endian ELF64 input")
    if machine == 183:
        architecture = ARCH_AARCH64
        relative_relocation = R_AARCH64_RELATIVE
    elif machine == 62:
        architecture = ARCH_X86_64
        relative_relocation = R_X86_64_RELATIVE
    elif machine == 243:
        architecture = ARCH_RISCV64
        relative_relocation = R_RISCV_RELATIVE
    else:
        fail(f"unsupported ELF machine {machine}; expected AArch64, x86_64, or RISC-V")
    if elf_type not in (2, 3):
        fail("expected a linked ELF executable")

    phoff, shoff = elf[5], elf[6]
    phentsize, phnum = elf[9], elf[10]
    shentsize, shnum = elf[11], elf[12]
    if phentsize < 56 or phoff + phentsize * phnum > len(data):
        fail("invalid ELF program-header table")
    if shentsize < 64 or shoff + shentsize * shnum > len(data):
        fail("invalid ELF section-header table")

    loads = []
    for index in range(phnum):
        header = struct.unpack_from("<IIQQQQQQ", data, phoff + index * phentsize)
        p_type, p_flags, p_offset, p_vaddr, _, p_filesz, p_memsz, _ = header
        if p_type != 1:
            continue
        if p_offset + p_filesz > len(data) or p_filesz > p_memsz:
            fail("invalid PT_LOAD segment")
        loads.append((p_flags, p_offset, p_vaddr, p_filesz, p_memsz))
    if not loads:
        fail("ELF has no loadable segments")

    sections = []
    for index in range(shnum):
        sections.append(struct.unpack_from("<IIQQQQIIQQ", data, shoff + index * shentsize))
    relocation_sections = []
    for section in sections:
        _, section_type, _, _, offset, size, link, info, _, entsize = section
        if section_type in (4, 9) and size:
            relocation_sections.append((section_type, offset, size, link, info, entsize))
        if section_type == 11 and size:  # SHT_DYNSYM
            if entsize != 24 or size % entsize or link >= len(sections):
                fail("invalid ELF dynamic symbol table")
        if offset + size > len(data) and section_type != 8:  # SHT_NOBITS has no file bytes.
            fail("invalid ELF section")

    entry_value = elf[4]
    image_base = min(segment[2] for segment in loads)
    image_file_end = max(segment[2] + segment[3] for segment in loads)
    image_memory_end = max(segment[2] + segment[4] for segment in loads)
    image_size = image_file_end - image_base
    memory_size = image_memory_end - image_base
    entry_offset = entry_value - image_base
    if image_size <= 0 or memory_size < image_size or memory_size > MAX_IMAGE_SIZE:
        fail("ELF image size is invalid or exceeds 16 MiB")
    if image_base > 0xFFFFFFFF:
        fail("preferred image base does not fit MCB1 header")

    entry_is_executable = any(
        flags & 1 and vaddr <= entry_value < vaddr + memsz
        for flags, _, vaddr, _, memsz in loads
    )
    if not entry_is_executable or entry_offset >= image_size:
        fail("entry symbol is outside executable image bytes")

    image = bytearray(image_size)
    for _, file_offset, virtual_address, file_size, _ in loads:
        begin = virtual_address - image_base
        image[begin : begin + file_size] = data[file_offset : file_offset + file_size]

    relocations = []
    for section_type, offset, size, symtab_index, _, entsize in relocation_sections:
        # ET_DYN carries runtime RELA records; static relocation sections
        # (SHT_REL/SHT_RELA) describe linker work that is already complete.
        if elf_type != 3 or section_type != 4:
            fail("only ET_DYN images with RELA relocations are supported")
        if entsize != 24 or size % entsize:
            fail("invalid ELF64 RELA section")
        for cursor in range(offset, offset + size, entsize):
            place, info, addend = struct.unpack_from("<QQq", data, cursor)
            relocation_type = info & 0xFFFFFFFF
            symbol_index = info >> 32
            target_offset = place - image_base
            if target_offset < 0 or target_offset + 8 > image_size or target_offset % 8:
                fail("relocation target is outside the file-backed image or unaligned")
            if relocation_type == relative_relocation and symbol_index == 0:
                relocated_value = addend
            elif machine == 183 and relocation_type in (R_AARCH64_ABS64, R_AARCH64_GLOB_DAT, R_AARCH64_JUMP_SLOT):
                # The engine is self-contained: resolve its own PLT/GOT
                # symbols at pack time, then let the MCB loader slide those
                # addresses with the rest of the image.
                if symtab_index >= len(sections):
                    fail("dynamic relocation has an invalid symbol table")
                symtab_section = sections[symtab_index]
                if symtab_section[1] != 11 or symbol_index * 24 + 24 > symtab_section[5]:
                    fail("dynamic relocation references an invalid symbol")
                symbol_offset = symtab_section[4] + symbol_index * 24
                _, _, _, symbol_section, symbol_value, _ = struct.unpack_from("<IBBHQQ", data, symbol_offset)
                if symbol_section == 0:
                    fail("dynamic relocation references an undefined symbol")
                relocated_value = symbol_value + addend
            else:
                fail(f"unsupported relative relocation type {relocation_type} (symbol {symbol_index})")
            if relocated_value < 0 or relocated_value > 0xFFFFFFFFFFFFFFFF:
                fail("relocation value is outside the 64-bit address range")
            struct.pack_into("<Q", image, target_offset, relocated_value)
            relocations.append(target_offset)

    if len(set(relocations)) != len(relocations):
        fail("ELF contains duplicate relocation targets")

    if relocations or elf_type == 3:
        if image_base % RELOCATABLE_HEADER_SIZE != 0:
            fail("relocatable image base must be page-aligned")
        # A page-aligned image base preserves AArch64 ADRP-relative references
        # when the whole block is slid. MCB blocks are loaded at page-aligned
        # addresses, so leave padding between metadata and image bytes.
        header_size = RELOCATABLE_HEADER_SIZE
        relocation_table_offset = header_size + memory_size
        total_size = relocation_table_offset + len(relocations) * 4
        header = HEADER.pack(
            MAGIC, RELOCATABLE_VERSION, header_size, architecture, ABI_MEMORY_V1,
            image_size, memory_size, entry_offset, 4, image_base,
        )
        extension = struct.pack("<IIII", relocation_table_offset, len(relocations), total_size, 0)
        table = b"".join(struct.pack("<I", relocation) for relocation in relocations)
        padding = bytes(header_size - HEADER.size - len(extension))
        return header + extension + padding + image + bytes(memory_size - image_size) + table

    header = HEADER.pack(
        # AArch64 ADRP uses page-relative addressing. Keep the payload's
        # runtime address page-aligned even for legacy fixed/PIC MCB1 blocks.
        MAGIC, VERSION, RELOCATABLE_HEADER_SIZE, architecture, ABI_MEMORY_V1,
        image_size, memory_size, entry_offset,
        1 if image_base == 0 else 2, 0 if image_base == 0 else image_base,
    )
    return header + bytes(RELOCATABLE_HEADER_SIZE - HEADER.size) + image


def main():
    if len(sys.argv) != 3:
        fail("usage: pack_mcb.py INPUT.elf OUTPUT.mcb")
    source, destination = Path(sys.argv[1]), Path(sys.argv[2])
    destination.write_bytes(pack(source))


if __name__ == "__main__":
    main()
