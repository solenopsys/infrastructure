#!/usr/bin/env python3
"""Apply the mechanical Zig 0.17 API updates to the extracted compiler sources."""

from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent
SRC = ROOT / "src"


def replace_stack_fallback(text: str) -> str:
    # Replace declarations of the removed std.heap.stackFallback API and their
    # paired .get() calls. A fallback allocator is not required for correctness.
    pattern = re.compile(r"var\s+(\w+)\s*=\s*std\.heap\.stackFallback\(")
    offset = 0
    while match := pattern.search(text, offset):
        name = match.group(1)
        start = match.end()
        depth, i = 1, start
        while i < len(text) and depth:
            if text[i] == "(":
                depth += 1
            elif text[i] == ")":
                depth -= 1
            i += 1
        if depth:
            break
        args = text[start : i - 1]
        comma_depth, split = 0, -1
        for j, char in enumerate(args):
            if char == "(":
                comma_depth += 1
            elif char == ")":
                comma_depth -= 1
            elif char == "," and comma_depth == 0:
                split = j
        if split < 0:
            offset = i
            continue
        allocator = args[split + 1 :].strip()
        end = i
        while end < len(text) and text[end].isspace():
            end += 1
        if end < len(text) and text[end] == ";":
            end += 1
        text = text[: match.start()] + f"const {name} = {allocator};" + text[end:]
        text = re.sub(rf"\b{re.escape(name)}\.get\(\)", name, text)
        offset = match.start() + len(f"const {name} = {allocator};")
    return text


changed = []
for path in SRC.rglob("*.zig"):
    original = path.read_text()
    updated = replace_stack_fallback(original)
    updated = updated.replace(".initEmpty()", ".empty")
    updated = updated.replace("NeedsJSXType{}", ".{}")
    # Zig 0.17's extracted list wrapper exposes an indexed pointer accessor.
    updated = re.sub(r"\.mut\((\d+)\)", r".at(\1)", updated)
    if updated != original:
        path.write_text(updated)
        changed.append(path.relative_to(ROOT).as_posix())

print("\n".join(changed))
