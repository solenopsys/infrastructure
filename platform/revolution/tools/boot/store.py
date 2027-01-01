"""Immutable SHA-256 boot blocks, independent of the live guest data disk."""
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import tempfile

CHUNK = 1 << 20
ROLES = ("kernel", "owner", "disk", "network", "hw")
# Exclusive file and memory bounds imposed by detonation_kvm.nz.
LIMIT = dict(kernel=64 * CHUNK, owner=CHUNK, hw=CHUNK, disk=CHUNK, network=32 * CHUNK)
ADDRESS = dict(owner=0x4100000, hw=0x4200000, disk=0x4300000, network=0x4400000)
TARGET = "revolution-x86_64-kvm-rvbuddy1"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def encode(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def check_hash(key):
    require(isinstance(key, str) and re.fullmatch("[0-9a-f]{64}", key), "invalid block hash")
    return key


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def publish(path, data):
    """Durable replacement on one filesystem. Never truncate the old file."""
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
            os.replace(tmp, path)
            sync_dir(path.parent)
        finally:
            tmp.unlink(missing_ok=True)


def validate_kernel(data):
    require(len(data) >= 64 and data[:6] == b"\x7fELF\x02\x01" and
            struct.unpack_from("<HH", data, 16) == (2, 62), "expected x86_64 ELF executable")
    entry, pos = struct.unpack_from("<QQ", data, 24)
    stride, count = struct.unpack_from("<HH", data, 54)
    require(stride == 56 and pos + count * stride <= len(data), "invalid ELF headers")
    end = 0x100000
    executable = False
    for i in range(count):
        kind, flags, offset, addr, physical, size, memory, _ = struct.unpack_from(
            "<IIQQQQQQ", data, pos + i * stride)
        if kind != 1:
            continue
        require(end <= addr == physical and addr + memory <= 0x4000000 and
                size <= memory and offset + size <= len(data), "invalid kernel load segment")
        executable |= bool(flags & 1 and addr <= entry < addr + size)
        end = addr + memory
    require(executable, "invalid kernel entry")


def validate_image(role, data):
    require(0 < len(data) <= LIMIT[role], f"invalid {role} length")
    if role == "kernel":
        return validate_kernel(data)
    require(len(data) >= 32, "short MCB")
    magic, version, header, arch, abi, size, memory, entry, flags, base = struct.unpack_from(
        "<4sHHHHIIIII", data)
    require(magic == b"MCB1" and (arch, abi) == (2, 1) and entry < size <= memory <= 16 * CHUNK
            and header + memory <= LIMIT[role] and header + size <= len(data), f"invalid {role} MCB")
    if version == 1:
        require(header in (32, 4096) and (flags, base) in ((1, 0), (2, ADDRESS[role] + header)),
                "invalid fixed MCB address")
    else:
        require(version == 2 and header == 4096 and flags == 4, "invalid MCB version")
        table, count, total, reserved = struct.unpack_from("<IIII", data, 32)
        require(table == header + memory and total == len(data) == table + count * 4
                and reserved == 0 and count <= size // 8, "invalid relocation table")
        for (offset,) in struct.iter_unpack("<I", data[table:]):
            require(offset % 8 == 0 and offset + 8 <= size, "invalid relocation")


class Store:
    def __init__(self, root):
        self.publisher = None
        self.original = None
        self.root = Path(root)
        self.blocks = self.root / "blocks"
        self.blocks.mkdir(mode=0o700, parents=True, exist_ok=True)
        sync_dir(self.root)

    def get(self, key):
        path = self.blocks / check_hash(key)
        with path.open("rb") as f:
            data = f.read(CHUNK + 1)
        require(len(data) <= CHUNK and digest(data) == key, f"corrupt boot block {key}")
        return data

    def put(self, data):
        # Same physical hashing convention as make_boot_disk.py and Buddy.
        require(0 < len(data) <= CHUNK, "block length out of range")
        block = data.ljust(1 << max(12, (len(data) - 1).bit_length()), b"\0")
        key = digest(block)
        path = self.blocks / key
        if not path.exists():
            publish(path, block)
        self.get(key)
        return key

    def metadata(self, key, kind):
        item = json.loads(self.get(key).rstrip(b"\0"))
        require(isinstance(item, dict) and item.get("format") == kind, f"expected {kind}")
        return item

    def boot_block(self, version, success):
        return self.put(encode(dict(format="RVBOOT2", start_hashes=[check_hash(version)], boot_ok=success)))

    def version(self, boot, success):
        item = self.metadata(boot, "RVBOOT2")
        starts = item.get("start_hashes")
        require(item.get("boot_ok") is success and isinstance(starts, list) and len(starts) == 1,
                "invalid boot block")
        return check_hash(starts[0])

    def manifest(self, version):
        item = self.metadata(version, "RVSTART2")
        images = item.get("images")
        require(item.get("target") == TARGET and isinstance(images, dict) and
                set(images) == set(ROLES), "incompatible release")
        return images

    def stage(self, files, base=None):
        require(isinstance(files, dict) and files and set(files) <= set(ROLES), "invalid image roles")
        images = self.manifest(base) if base else {}
        for role, path in files.items():
            with Path(path).open("rb") as f:
                data = f.read(LIMIT[role] + 1)
            validate_image(role, data)
            images[role] = dict(size=len(data), chunks=[
                self.put(data[i:i + CHUNK]) for i in range(0, len(data), CHUNK)])
        version = self.put(encode(dict(format="RVSTART2", target=TARGET, images=images)))
        self.resolve(version)
        return version

    def resolve(self, version, output=None, source=None):
        """Verify every referenced chunk, optionally import missing blocks or assemble files."""
        check_hash(version)
        if self.publisher and version != self.original:
            from .signature import verify
            signature = ((source or self).root / (version + ".sig")).read_bytes()
            verify(version, self.publisher, signature)
            if source:
                publish(self.root / (version + ".sig"), signature)
        if source and not (self.blocks / version).exists():
            require(self.put(source.get(version)) == version, "invalid manifest padding")
        images = self.manifest(version)
        for role in ROLES:
            image = images[role]
            require(isinstance(image, dict), "invalid image")
            size, chunks = image.get("size"), image.get("chunks")
            require(type(size) is int and 0 < size <= LIMIT[role] and isinstance(chunks, list)
                    and len(chunks) == (size + CHUNK - 1) // CHUNK, f"invalid {role} layout")
            data = bytearray()
            for key in chunks:
                if source and not (self.blocks / check_hash(key)).exists():
                    require(self.put(source.get(key)) == key, "invalid block padding")
                block = self.get(key)
                n = min(size - len(data), CHUNK)
                require(len(block) == 1 << max(12, (n - 1).bit_length()) and not any(block[n:]),
                        "invalid image padding")
                data.extend(block[:n])
            validate_image(role, data)
            if output:
                publish(output / role, data)
