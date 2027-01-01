"""CASE v2. Each file under blocks/ is a complete, hash-addressed Buddy block."""

import argparse
import hashlib
import json
import struct
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[2] / "business/converged/core/native/ai/case/models"
STORE = HERE / "zig-out/model"
MIB = 1 << 20
PAGE = 4096
MAGIC = b"CASEGB02"
ROOT = struct.Struct("<8s32s11I32s")
ONNX = "313f6623e7062eb2aea0b00c4a87cfed17eef8df09f9223d52f25eb68a14b2c5"
BPE = "abe4314943107860c829d933d97e0be447b27ec5a4528e925fb5fce12afe6f99"
OPS = [
    "Constant",
    "Shape",
    "Gather",
    "Cast",
    "Range",
    "Unsqueeze",
    "ReduceMean",
    "Sub",
    "Pow",
    "Add",
    "Sqrt",
    "Div",
    "Mul",
    "ConstantOfShape",
    "GreaterOrEqual",
    "And",
    "Flatten",
    "Reshape",
    "Concat",
    "Equal",
    "Where",
    "Expand",
    "Abs",
    "LessOrEqual",
    "MatMul",
    "Transpose",
    "Cos",
    "Sin",
    "Split",
    "Squeeze",
    "Slice",
    "Neg",
    "Softmax",
    "IsNaN",
    "Sigmoid",
]


def sha(data):
    return hashlib.sha256(data).digest()


def checked(path, digest):
    with path.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != digest:
            raise ValueError(f"Unsupported CASE export: {path}")


def token_table(path):
    # Reproduce case/src/tokenizer.zig, including byteSymbol and merge tie order.
    model = json.loads(path.read_bytes())["model"]
    vocab = model["vocab"]

    def symbol(b):
        return chr(
            b
            if 33 <= b <= 126 or 161 <= b <= 172 or b >= 174
            else b + 256
            if b < 33
            else b + 162
            if b < 161
            else 323
        )

    initial = [vocab.get(symbol(b), 0xFFFFFFFF) for b in range(256)]
    pairs = {}
    for rank, (a, b) in enumerate(model["merges"]):
        # Six merges in this export produce strings absent from the vocabulary.
        pairs[vocab[a], vocab[b]] = (rank, vocab.get(a + b, 0xFFFFFFFF))
    table = bytearray(struct.pack("<257I", len(pairs), *initial))
    for (a, b), (rank, result) in sorted(pairs.items()):
        table.extend(struct.pack("<4I", a, b, rank, result))
    return table


def compress_weights(raw):
    """One Zstandard frame over four byte lanes. Preserve every FP32 bit."""
    import zstandard

    if not raw or len(raw) % 4:
        raise ValueError("Expected nonempty 32-bit aligned weight data")
    encoder = zstandard.ZstdCompressor(level=5).compressobj(size=len(raw))
    packed = bytearray()
    for lane in range(4):
        packed.extend(encoder.compress(raw[lane::4]))
    packed.extend(encoder.flush())
    return packed


def convert(source, store):
    import onnx
    from onnx import helper, numpy_helper

    model_path = source / "granite97.onnx"
    tokenizer = source / "tokenizer.json"
    checked(model_path, ONNX)
    checked(tokenizer, BPE)
    model = onnx.load(model_path, load_external_data=False)
    g = model.graph
    blocks = store / "blocks"
    blocks.mkdir(parents=True, exist_ok=True)

    def put(blob, size):
        if len(blob) > size:
            raise ValueError("Block overflow")
        data = bytes(blob).ljust(size, b"\0")
        key = sha(data)
        path = blocks / key.hex()
        if not path.exists() or sha(path.read_bytes()) != key:
            path.write_bytes(data)
        return key

    def pages(data, size=MIB):
        return [put(data[i : i + size], size) for i in range(0, len(data), size)]

    # Allocate IDs in source order. The outputs of Split get consecutive IDs.
    ids = {v.name: i for i, v in enumerate(g.input)}
    tensors = bytearray()
    weights = bytearray()
    nodes = bytearray()

    def tensor(t):
        a = numpy_helper.to_array(t)
        if t.data_type == 9:
            a = a.astype("<i8")
        if t.data_type not in (1, 7, 9) or len(t.dims) > 5:
            raise ValueError(t.name)
        weights.extend(bytes(-len(weights) % 64))
        i = len(tensors) // 32
        tensors.extend(
            struct.pack(
                "<8I",
                t.data_type,
                len(weights),
                len(t.dims),
                *t.dims,
                *([1] * (5 - len(t.dims))),
            )
        )
        weights.extend(a.tobytes())
        return i

    for t in g.initializer:
        ids[t.name] = 2 + tensor(t)
    for n in g.node:
        inputs = [ids[name] for name in n.input]
        first = len(ids)
        for name in n.output:
            ids[name] = len(ids)
        attrs = []
        for a in n.attribute:
            value = helper.get_attribute_value(a)
            if a.name == "value":
                attrs.append(tensor(value))
            elif a.name in ("axis", "allowzero", "to"):
                attrs.append(value)
            elif a.name in ("axes", "perm"):
                attrs.extend(value)
            else:
                raise ValueError(a.name)
        record = [
            OPS.index(n.op_type),
            len(inputs),
            len(n.output),
            first,
            *inputs,
            *([0] * (5 - len(inputs))),
            *attrs,
        ]
        nodes.extend(struct.pack("<16i", *record, *([0] * (16 - len(record)))))
    graph = nodes + tensors
    graph_keys = pages(graph, PAGE)
    del model, g
    raw_len, raw_hash = len(weights), sha(weights)
    packed = compress_weights(weights)
    weights.clear()
    packed_len = len(packed)
    weight_keys = pages(packed)
    packed.clear()
    tokens = token_table(tokenizer)
    token_keys = pages(tokens)
    index = put(b"".join([*graph_keys, *weight_keys, *token_keys]), 16384)
    root = put(
        ROOT.pack(
            MAGIC,
            index,
            len(nodes) // 64,
            len(tensors) // 32,
            len(ids),
            ids["last_hidden"],
            len(weight_keys),
            len(token_keys),
            74,
            14,
            len(graph_keys),
            packed_len,
            raw_len,
            raw_hash,
        ),
        4096,
    )
    pointer = store / "root.tmp"
    pointer.write_text(root.hex() + "\n")
    pointer.replace(store / "root")
    print(
        f"{root.hex()}  {len(nodes) // 64} nodes, {len(weight_keys)} weight blocks, "
        f"{len(token_keys)} BPE blocks, weights {raw_len} -> {packed_len} bytes"
    )


def assemble(store, output):
    """Resolve the graph into a contiguous boot image. No ONNX dependency."""
    root_key = bytes.fromhex((store / "root").read_text())

    def get(key, size):
        data = (store / "blocks" / key.hex()).read_bytes()
        if len(data) != size or sha(data) != key:
            raise ValueError(f"Corrupt block {key.hex()}")
        return data

    root = get(root_key, 4096)
    magic, index, _, _, _, _, weights, tokens, _, _, graph_pages, size, raw_size, _ = (
        ROOT.unpack_from(root)
    )
    if (
        magic != MAGIC
        or (graph_pages, tokens) != (36, 7)
        or not 0 < weights <= 184
        or weights != (size + MIB - 1) // MIB
        or not 0 < raw_size <= 372 * MIB
        or raw_size % 4
    ):
        raise ValueError("Invalid CASEGB02 root. Reconvert with blocks.py")
    keys = get(index, 16384)
    with output.open("wb") as out:
        out.write(root)
        out.write(keys)
        for i in range(graph_pages + weights + tokens):
            out.write(get(keys[32 * i : 32 * i + 32], PAGE if i < graph_pages else MIB))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--store", type=Path, default=STORE)
    args = parser.parse_args()
    convert(args.source, args.store)
