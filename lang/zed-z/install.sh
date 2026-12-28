#!/bin/sh
set -eu
cd "$(dirname "$0")"
root=$(pwd -P)
installed="${XDG_DATA_HOME:-$HOME/.local/share}/zed/extensions/installed"
link="$installed/solenopsys-z"
if [ -e "$link" ] || [ -L "$link" ]; then
    if [ "$(readlink "$link" || true)" != "$root" ]; then
        echo "Another installation exists at $link" >&2
        exit 1
    fi
fi

mkdir -p grammars "$installed"
tmp=$(mktemp -d grammars/.build.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

build_grammar() {
    name=$1
    src="../tree-sitter-z/$name/src/parser.c"
    if [ ! -f "$src" ]; then
        echo "Missing $src (run npm run generate in lang/tree-sitter-z first)" >&2
        exit 1
    fi
    if command -v zig >/dev/null 2>&1; then
        zig cc -target wasm32-wasi -Oz -fPIC -c "$src" -o "$tmp/$name.o"
        zig wasm-ld -shared --no-entry --export="tree_sitter_$name" --strip-all \
            "$tmp/$name.o" -o "$tmp/$name.wasm"
    else
        mkdir -p "$tmp/inc"
        printf '#pragma once\n#include <stddef.h>\nvoid *malloc(size_t);\nvoid *calloc(size_t, size_t);\nvoid *realloc(void *, size_t);\nvoid free(void *);\nvoid abort(void);\n' > "$tmp/inc/stdlib.h"
        CLANG="${CLANG:-$(command -v clang || echo /usr/lib/llvm21/bin/clang)}"
        WASMLD="${WASMLD:-$(command -v wasm-ld || echo /usr/lib/llvm21/bin/wasm-ld)}"
        "$CLANG" --target=wasm32-unknown-unknown -Oz -fPIC -fno-builtin \
            -isystem "$tmp/inc" -c "$src" -o "$tmp/$name.o"
        "$WASMLD" --experimental-pic -shared --no-entry --export="tree_sitter_$name" --strip-all --allow-undefined \
            "$tmp/$name.o" -o "$tmp/$name.wasm"
    fi
    mv "$tmp/$name.wasm" "grammars/$name.wasm"
}

for g in nz sz xz cz; do
    build_grammar "$g"
done

if [ ! -L "$link" ]; then
    ln -s "$root" "$link"
else
    touch -h "$link"
fi
