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
# Expose a separate grammar while the parser still uses Zig's symbol.
zig cc -target wasm32-wasi -Oz -fPIC -Dtree_sitter_zig=tree_sitter_z \
    -c ../tree-sitter-z/src/parser.c -o "$tmp/parser.o"
zig wasm-ld -shared --no-entry --export=tree_sitter_z --strip-all \
    "$tmp/parser.o" -o "$tmp/z.wasm"
mv "$tmp/z.wasm" grammars/z.wasm
if [ ! -L "$link" ]; then
    ln -s "$root" "$link"
else
    touch -h "$link"
fi
