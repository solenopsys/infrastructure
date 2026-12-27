#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
./z vm-build
source_file=$(mktemp)
trap 'rm -f "$source_file"' EXIT

run() {
    zig-out/vm/host zig-out/vm/guest.elf "$source_file" "$@"
}

check() {
    printf 'fn f(x: u64, y: u64) u64 { return %s; }\n' "$1" > "$source_file"
    actual=$(run "$2" "$3")
    if [ "$actual" != "$4" ]; then
        echo "$1: expected $4, got $actual" >&2
        exit 1
    fi
}

check 'x *% y +% 5' 6 7 47
check '(x +% y) *% (x -% y)' 10 3 91
check 'x -% (y -% x)' 7 3 11
check 'x +% 1' 18446744073709551615 0 0
check '0xffffffffffffffff -% y' 0 1 18446744073709551614
check 'y *% x' 2 9223372036854775809 2
check '42' 0 0 42

test "$(zig-out/vm/host zig-out/vm/guest.elf examples/shared.nz 4 5)" = 81

test "$(zig-out/vm/host zig-out/vm/guest.elf examples/total.nz 6 7)" = 37

for expression in 'x + y' 'unknown' 'x +%' '18446744073709551616'; do
    printf 'fn f(x: u64, y: u64) u64 { return %s; }\n' "$expression" > "$source_file"
    if msg=$(run 1 2 2>&1) || [ "$msg" != 'z vm: invalid or unsupported source' ]; then
        echo "unexpected result for $expression: $msg" >&2
        exit 1
    fi
done
echo 'KVM: 9 execution and 4 rejection cases passed'
