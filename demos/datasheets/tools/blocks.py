"""Datasheets v1 storage and binary NRPC transport."""
import ctypes as c
from functools import cache
import hashlib
import json
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[3]
LIMIT = 1 << 20
CHUNK = 960 * 1024
HEADER = struct.Struct("<II")
SCHEMA = "datasheet/v1"
GATEWAY = ROOT / "rutines/quic-transport/zig-out/lib/libdetonation_gateway.so"


class Call(c.Structure):
    _fields_ = [("service", c.c_char_p), ("method", c.c_char_p),
                ("payload", c.c_char_p), ("length", c.c_size_t),
                ("raw", c.c_bool), ("output", c.c_void_p),
                ("capacity", c.c_size_t), ("written", c.c_size_t)]


@cache
def batch_function():
    gateway = c.CDLL(str(GATEWAY))
    batch = gateway.detonation_nrpc_batch
    batch.argtypes = [c.c_char_p, c.c_uint16, c.c_char_p, c.c_char_p,
                      c.POINTER(Call), c.c_size_t, c.c_uint16]
    batch.restype = c.c_ssize_t
    return batch


def rpc(profile, requests):
    """Pass bytes unchanged, encode structured service arguments as JSON."""
    batch = batch_function()
    if not 1 <= len(requests) <= 32:
        raise ValueError("Invalid batch size")
    calls = (Call * len(requests))()
    outputs = []
    for i, (service, method, args) in enumerate(requests):
        binary = isinstance(args, bytes)
        body = args if binary else json.dumps(args, separators=(",", ":")).encode()
        buf = c.create_string_buffer(4096 if method in ("put_raw", "put_batch") else 2 * LIMIT)
        outputs.append(buf)
        calls[i] = Call(service.encode(), method.encode(), body, len(body), binary,
                        c.addressof(buf), len(buf), 0)
    status = batch(profile["address"].encode(), profile["port"], profile["ca_file"].encode(),
                   profile["auth"].encode(), calls, len(calls), profile.get("packet_size", 1200))
    if status < 0:
        raise RuntimeError(f"QUIC batch failed ({status})")
    if status:
        i = status - 1
        raise RuntimeError(f"{requests[i][:2]} failed: {outputs[i][:calls[i].written]!r}")
    return [buf[:call.written] if call.method == b"get_raw" else json.loads(buf[:call.written])
            for call, buf in zip(calls, outputs)]


lz4 = c.CDLL("liblz4.so.1")
for fn in (lz4.LZ4_compress_default, lz4.LZ4_decompress_safe):
    fn.argtypes = [c.c_char_p, c.c_void_p, c.c_int, c.c_int]
    fn.restype = c.c_int


def digest(data):
    return hashlib.sha256(data).hexdigest()


def pad(data):
    if not 0 < len(data) <= LIMIT:
        raise ValueError("Invalid Buddy block length")
    return data.ljust(max(4096, 1 << (len(data) - 1).bit_length()), b"\0")


def compress(raw):
    if not 0 < len(raw) <= CHUNK:
        raise ValueError("Invalid LZ4 chunk size")
    buf = c.create_string_buffer(lz4.LZ4_compressBound(len(raw)))
    n = lz4.LZ4_compress_default(raw, buf, len(raw), len(buf))
    if n <= 0:
        raise ValueError("LZ4 compression failed")
    return pad(HEADER.pack(n, len(raw)) + buf[:n])


def decompress(block):
    n, size = HEADER.unpack_from(block)
    if not 0 < size <= CHUNK or not 0 < n <= len(block) - HEADER.size:
        raise ValueError("Invalid LZ4 header")
    buf = c.create_string_buffer(size)
    if lz4.LZ4_decompress_safe(block[8:8+n], buf, n, size) != size:
        raise ValueError("Bad LZ4 data")
    return buf.raw


def put(profile, blocks, replicas, counts):
    items = [(digest(b), b) for b in blocks]
    publish(profile, items, replicas, counts)
    return [h for h, _ in items]


def publish(profile, items, replicas, counts):
    if not 1 <= replicas <= len(profile.get("nodes") or [profile]):
        raise ValueError("Invalid replica count")
    items = list(dict(items).items())
    # A full 1 MiB block and its metadata fit the current Gates frame.
    # Keep replica placement and remote acknowledgements on the normal path.
    local = len(profile.get("nodes") or [profile]) == 1
    pending = []
    for h, block in items:
        if not 4096 <= len(block) <= LIMIT or len(block) & (len(block) - 1):
            raise ValueError("Invalid block class")
        if (not local or not pending or len(pending[-1]) == 8
                or sum(len(b) for _, b in pending[-1]) + len(block) > LIMIT + 256 * 1024):
            pending.append([])
        pending[-1].append((h, block))
    for i in range(0, len(pending), 8):
        calls = []
        for group in pending[i:i+8]:
            if len(group) == 1:
                calls.append(("mosaic", "put_raw", bytes([replicas]) + group[0][1]))
            else:
                classes = bytes(len(b).bit_length() - 13 for _, b in group)
                calls.append(("mosaic", "put_batch", bytes([len(group)]) + classes
                              + b"".join(b for _, b in group)))
        for group, reply in zip(pending[i:i+8], rpc(profile, calls), strict=True):
            if len(group) > 1:
                if reply["hashes"] != [h for h, _ in group]:
                    raise ValueError("Unexpected group acknowledgement")
                counts[0] = counts.get(0, 0) + len(group)
                continue
            expected, block = group[0]
            if (reply["hash"] != expected or reply["size"] != len(block)
                    or reply["replicas"] != replicas):
                raise ValueError("Unexpected Mosaic acknowledgement")
            for node in reply["nodes"]:
                counts[node] = counts.get(node, 0) + 1


def get(profile, hashes):
    for i in range(0, len(hashes), 8):
        group = hashes[i:i+8]
        replies = rpc(profile, [("mosaic", "get_raw", bytes.fromhex(h)) for h in group])
        for h, block in zip(group, replies, strict=True):
            if digest(block) != h:
                raise ValueError("Mosaic block digest mismatch")
            yield block


def prepare_blob(raw):
    if not raw:
        raise ValueError("Empty blob")
    blocks = [compress(raw[i:i+CHUNK]) for i in range(0, len(raw), CHUNK)]
    return blocks, dict(codec="lz4", raw_size=len(raw), sha256=digest(raw),
                        compressed_size=sum(HEADER.unpack_from(b)[0] for b in blocks),
                        blocks=[digest(b) for b in blocks])


def store_blob(profile, raw, replicas, counts):
    blocks, meta = prepare_blob(raw)
    publish(profile, zip(meta["blocks"], blocks), replicas, counts)
    return meta


def prepare_pdf(raw, record):
    blocks, content = prepare_blob(raw)
    if content["sha256"] != record["pdf_sha256"] or len(raw) != record["pdf_size"]:
        raise ValueError("Catalog PDF mismatch")
    meta = dict(schema=SCHEMA, type="datasheet", mime="application/pdf",
                filename=Path(record["pdf_zip_member"]).name,
                **content)
    block = pad(json.dumps(meta, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode())
    address = digest(block)
    return [*zip(content["blocks"], blocks), (address, block)], {"schema": SCHEMA, "meta": address}


def read_blob(profile, meta):
    if (meta["codec"] != "lz4" or not meta["blocks"]
            or len(meta["blocks"]) != (meta["raw_size"] + CHUNK - 1) // CHUNK):
        raise ValueError("Invalid chunk layout")
    chunks = []
    compressed = 0
    for block in get(profile, meta["blocks"]):
        compressed += HEADER.unpack_from(block)[0]
        chunks.append(decompress(block))
    raw = b"".join(chunks)
    if (len(raw) != meta["raw_size"] or digest(raw) != meta["sha256"]
            or compressed != meta["compressed_size"]):
        raise ValueError("Blob integrity failure")
    return raw


def read_pdf(profile, sha, reference):
    if reference["schema"] != SCHEMA:
        raise ValueError("Unknown reference version")
    block, = get(profile, [reference["meta"]])
    meta = json.loads(block.rstrip(b"\0"))
    if (meta["schema"] != SCHEMA or meta["type"] != "datasheet"
            or meta["mime"] != "application/pdf" or not meta["filename"] or meta["sha256"] != sha):
        raise ValueError("Invalid datasheet metadata")
    return read_blob(profile, meta)
