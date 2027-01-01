#!/bin/sh
set -eu
cd "$(dirname "$0")"
root=$(pwd -P)
installed="${XDG_DATA_HOME:-$HOME/.local/share}/zed/extensions/installed"
link="$installed/solenopsys-z"
previous=$(readlink "$link" || true)
legacy="${root%/lang/zed-z}/tools/zed-z"
if [ -e "$link" ] || [ -L "$link" ]; then
    if [ "$previous" != "$root" ] && { [ -e "$link" ] || [ "$previous" != "$legacy" ]; }; then
        echo "Another installation exists at $link" >&2
        exit 1
    fi
fi

mkdir -p grammars "$installed"
tmp=$(mktemp -d "$root/grammars/.build.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

build_grammar() {
    name=$1
    src="../tree-sitter-z/$name/src/parser.c"
    if [ "$name" = az ]; then
        cli="$root/../tree-sitter-z/node_modules/.bin/tree-sitter"
        if [ ! -x "$cli" ]; then
            cli=$(command -v tree-sitter || true)
        fi
        if [ -z "$cli" ]; then
            echo "Install tree-sitter-cli 0.25 or run npm ci in lang/tree-sitter-z" >&2
            exit 1
        fi
        (cd ../tree-sitter-z/az && "$cli" generate --abi 14 -o "$tmp/az")
        src="$tmp/az/parser.c"
    fi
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
}

for g in nz az sz xz cz; do
    build_grammar "$g"
done
mv "$tmp"/*.wasm grammars/

if [ "$previous" = "$root" ]; then
    touch -h "$link"
else
    ln -sfn "$root" "$link"
fi
