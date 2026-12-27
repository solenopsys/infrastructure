#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p zig-out/vm
.zig-cache/host/zc build-exe guest.zig -target x86_64-freestanding -O ReleaseSmall \
    -fno-llvm -fno-lld -fentry=z_compile -femit-bin=zig-out/vm/guest.elf
cc -std=gnu11 -O2 -Wall -Wextra -Werror host/linux/kvm.c -o zig-out/vm/host
