"""CODE block format helpers. Addresses hash zero-padded BuddyBlocks."""
import hashlib
import json

LIMIT = 1 << 20

def padded(data):
    if len(data) > LIMIT:
        raise ValueError('block exceeds 1 MiB')
    return data.ljust(max(4096, 1 << (max(len(data), 1) - 1).bit_length()), b'\0')

def address(block):
    return 'sha256:' + hashlib.sha256(block).hexdigest()

def json_block(value):
    return padded(json.dumps(value, ensure_ascii=False, separators=(',', ':')).encode())

def file_blocks(raw):
    blocks = []
    chunks = []
    # CODE balances the final one or two chunks, including an empty file.
    pos = 0
    while len(raw) - pos > 2 * LIMIT:
        part = raw[pos:pos + LIMIT]; pos += LIMIT
        block = padded(part); blocks.append(block); chunks.append({'bytes': len(part), 'hash': address(block)})
    tail = raw[pos:]
    count = max(1, (len(tail) + LIMIT - 1) // LIMIT)
    base, extra = divmod(len(tail), count)
    for i in range(count):
        size = base + (i < extra)
        part, tail = tail[:size], tail[size:]
        block = padded(part); blocks.append(block); chunks.append({'bytes': len(part), 'hash': address(block)})
    manifest = {'chunks': chunks, 'codec': 'none', 'digest': 'sha256:' + hashlib.sha256(raw).hexdigest(), 'size': len(raw), 'type': 'file', 'v': 1}
    block = json_block(manifest); blocks.append(block)
    return blocks, address(block)
