"""List candidate datasheet/v1 metadata in a read-only raw disk image.

A physical scan may include uncommitted or retired records. Use the live
Mosaic index to determine reachability. No PDF data is extracted.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

PAGE = 4096
LIMIT = 1 << 20
HASH = re.compile(r"[0-9a-f]{64}")


def scan(image):
    # Canonical JSON from prepare_pdf begins with the sorted "blocks" key.
    with image.open("rb") as src:
        while data := src.read(LIMIT):
            base = src.tell() - len(data)
            for match in re.finditer(rb'\{"blocks":\[', data):
                pos = base + match.start()
                if pos % PAGE:
                    continue
                resume = src.tell()
                src.seek(pos)
                raw = src.read(LIMIT)
                src.seek(resume)
                encoded = raw.partition(b"\0")[0]
                size = max(PAGE, 1 << (len(encoded) - 1).bit_length())
                if len(raw) < size or any(raw[len(encoded):size]):
                    continue
                try:
                    obj = json.loads(encoded)
                except (ValueError, RecursionError):
                    continue
                if (obj.get("schema") != "datasheet/v1" or obj.get("type") != "datasheet"
                        or obj.get("codec") != "lz4" or obj.get("mime") != "application/pdf"
                        or not isinstance(obj.get("filename"), str) or not obj["filename"]
                        or not isinstance(obj["blocks"], list) or not obj["blocks"]
                        or not all(isinstance(h, str) and HASH.fullmatch(h)
                                   for h in [obj.get("sha256"), *obj["blocks"]])):
                    continue
                yield dict(offset=pos, meta=hashlib.sha256(raw[:size]).hexdigest(), metadata=obj)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    for record in scan(parser.parse_args().image):
        print(json.dumps(record, ensure_ascii=False))
