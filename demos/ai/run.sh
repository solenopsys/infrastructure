#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
export CASE_ARCH="${CASE_ARCH:-x86_64}"
../../tools/Z/z build . -Darch="$CASE_ARCH"
if [[ ! -f zig-out/model/root ]] || ! python3 -c '
from blocks import STORE, MAGIC
key = (STORE / "root").read_text().strip()
raise SystemExit(not (STORE / "blocks" / key).read_bytes().startswith(MAGIC))
'; then
    uv run --no-project --python 3.12 --with-requirements requirements.txt blocks.py
fi
exec python3 serve.py "$@"
