#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p zig-out/vm
.zig-cache/host/zc build-exe guest.nz -target x86_64-freestanding -O ReleaseSmall \
    -fno-llvm -fno-lld -fentry=z_compile -femit-bin=zig-out/vm/guest.elf
.zig-cache/host/zc build-exe host/linux/kvm.nz -O ReleaseSmall -fno-llvm -fno-lld -femit-bin=zig-out/vm/host
