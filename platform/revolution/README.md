# Revolution

A Zig runtime prototype with per-CPU reactors, process supervision, IPC, and platform-specific hardware support. Detonation builds its services on this runtime; shared interfaces live in [revolution-abi](../../libs/revolution-abi/README.md).

From this directory, use Zig 0.17.0 and `zig build qemu-test` to run the QEMU integration test. QEMU and Python 3 are required.

## Node-local RutineSet lifecycle

The Owner uses `Runtime.install` to register linked descriptors and
`Runtime.installImages` to register resolved native program blocks. The
Owner validates and copies the catalog before starting sets marked for
autostart. Each set has an ID and one or more routine endpoints. An
authorized routine calls `Context.start` or `Context.stop` with the set ID.
The same operations are exposed to native MCBs through `revolution-abi`.
`Runtime.snapshot` reports installed sets, including stopped sets.

On AArch64 the Buddy boot manifest links native code blocks by hash.
`make_boot_disk.py` accepts each member as
`SET_ID:ENDPOINT:FLAGS=path.mcb`. Members with the same set ID belong
to one group, and must agree on autostart (flag 1). Flag 2 grants
the member permission to use the lifecycle API. Flag 4 requests the
Owner's `rutine_set.started` event before the member receives commands. Existing
`ENDPOINT:FLAGS=path.mcb` records form one set per endpoint.

The stock disk Owner can run a native catalog directly. From this directory,
`zig build qemu-native-set-test` boots the stock Owner and checks that a native
supervisor can start, reach, and stop both members of a set.

The boot loader supplies the Owner with verified blocks loaded at boot.
Runtime installation can also accept blocks resolved by another trusted
source. Hardware-isolated sets and on-demand reads by hash from a running
block store are outside the current executor.

## Boot media and application resources

Revolution loads the root Owner and native catalog from the Buddy boot
image. For a linked application it passes the resolved catalog and opens any
requested block device through the Revolution disk router. Applications use
the `SectorDevice` interface for read, write and flush. A boot image can
request a scratch-area persistence check with `--probe-storage` and reserve
application memory with `--heap-mib`.

The application recognizes its own boot profile. The kernel supplies the
profile bytes and device handles through the application boot interface.
