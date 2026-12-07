# Revolution

A Zig runtime prototype with per-CPU reactors, process supervision, IPC, and platform-specific hardware support. Detonation builds its services on this runtime; shared interfaces live in [revolution-abi](../../libs/revolution-abi/README.md).

From this directory, use Zig 0.17.0 and `zig build qemu-test` to run the QEMU integration test. QEMU and Python 3 are required.
