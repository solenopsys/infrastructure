# Revolution

A Zig runtime prototype with per-CPU reactors, process supervision, IPC, and platform-specific hardware support. Detonation builds its services on this runtime; shared interfaces live in [revolution-abi](../../libs/revolution-abi/README.md).

From this directory, use `../../tools/Z/z build . qemu-test` to run the QEMU integration test. QEMU and Python 3 are required.

## Device discovery profiles

VirtIO-MMIO discovery ranges are build inputs, not constants in the disk and network drivers. The default profile follows the selected bare-metal architecture: `platforms/qemu_x86_64.nz` for x86_64 and `platforms/qemu_aarch64.nz` for AArch64. A custom Zig config file can be selected with `-Ddevice-config=path/to/profile.zig`; it defines `mmio_base`, `mmio_stride`, and `mmio_slot_count`.

For example, Detonation's x86_64 KVM image can select the x86 profile with:

```sh
../../tools/Z/z build . qemu-node-kvm -Dkvm-x86=true -Ddevice-config=platforms/qemu_x86_64.nz -Dvsr-kv=true
```

This profile controls the current VirtIO-MMIO scan window. AWS Nitro devices use PCI, so the x86 guest now has ACPI MCFG/ECAM discovery plus native NVMe and ENA blocks. The NVMe block is exercised against QEMU's emulated NVMe controller; the ENA block follows Amazon's Linux C driver and builds for the x86 guest.

### Local Q35 PCI probe

To boot the x86 Revolution kernel in a separate QEMU `q35` VM with an emulated NVMe controller and a PCIe VirtIO network card, run:

```sh
../../tools/Z/z build . qemu-pci-probe -Dbaremetal-arch=x86_64 -Dpci-probe=true -Dhardware-crypto=false
```

The probe gets the PCIe ECAM range from ACPI MCFG, enumerates its bus range, and prints each function's vendor/device ID, class, and BAR0. It then initializes QEMU's NVMe controller and checks Identify, 4 KiB write, Flush, and read-back verification against a disposable disk. On x86 it gets the RSDP from a Multiboot2 ACPI tag when available, or from the standard BIOS RSDP search area.

Build the native x86 storage and network blocks with:

```sh
../../tools/Z/z build . storage-blocks network-blocks -Dbaremetal-arch=x86_64 -Ddevice-config=platforms/qemu_x86_64.nz -Dhardware-crypto=false
```

The sources live under `programs/drivers/` because each driver is a native Revolution MCB program: storage drivers are in `programs/drivers/storage/` (`nvme.nz`, `virtio_blk.nz`), and network drivers are in `programs/drivers/network/` (`ena.nz`, `virtio_net.nz`). NVMe is a general PCI storage standard, not an AWS-only interface; EBS on Nitro presents it, and QEMU can emulate it. ENA is Amazon's network adapter, so that driver is AWS-specific. The build still emits `zig-out/blocks/nvme.mcb` and `zig-out/blocks/ena.mcb` for the boot image. The ENA path is based on Amazon's [Linux ENA admin implementation](https://github.com/amzn/amzn-drivers/blob/master/kernel/linux/common/ena_com/ena_com.c), [register definitions](https://github.com/amzn/amzn-drivers/blob/master/kernel/linux/common/ena_com/ena_regs_defs.h), and [descriptor definitions](https://github.com/amzn/amzn-drivers/blob/master/kernel/linux/common/ena_com/ena_eth_io_defs.h). The NVMe command flow follows the [Linux PCI NVMe driver](https://github.com/torvalds/linux/blob/master/drivers/nvme/host/pci.c).

QEMU does not provide an ENA device model in this setup, so the ENA data path has not been exercised against hardware here. The Q35 probe validates NVMe I/O and PCI discovery; an ENA runtime check still requires an AWS Nitro instance. The bootable x86 HVM/UEFI image and AWS launch are separate remaining integration work.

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
`../../tools/Z/z build . qemu-native-set-test` boots the stock Owner and checks that a native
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

The x86 `boot-disk` image contains only the UEFI boot partition, Revolution
kernel, and static Buddy/driver blocks. It has no writable data partition and
does not write to an attached NVMe device during normal boot. The disposable
`qemu-boot-disk-test` image is built separately and requests an explicit
write/flush/readback check on a separate blank test disk.

## Trial kernel updates on local KVM nodes

The default Organic topology enables `managedBoot` for its single-VM Detonation nodes.
Set `"managedBoot": true` in custom topologies before provisioning a node. The
supervisor imports the initial trusted kernel, Owner, storage driver, network
driver and HW routine once. Later starts read the node's own OS index, so
rebuilding the workspace does not replace the installed release.

Run from the infrastructure root with Python 3, KVM, QEMU, Organic, the execute
and RVS1 plugins and the Detonation gateway installed. Rebuild the launcher and
command bytecode when upgrading an existing checkout.

```sh
(cd platform/detonation && ../../lang/Z/z build . vm)
bun --preload ./lang/transplit/bun-z-plugin.mjs tools/organic/scripts/build-commands.sz
organic=tools/organic/zig-out/z/organic
```

Start a new local environment with `"$organic" infra up`. An unmanaged VM needs
one planned shutdown and start under the supervisor. Do not run `infra up` to
stage updates on a live environment, as it restarts the topology. For a
standalone node the equivalent foreground command is
`DETONATION_BARE=1 python3 platform/revolution/tools/os_update.py serve /path/to/node 14431`.
Use one supervisor per directory and a dedicated port.

### Upload and switch

```sh
"$organic" node os-status '{"dir":".zig-cache/local-infra/cluster-1"}'
"$organic" node os-stage '{"dir":".zig-cache/local-infra/cluster-1","images":{"kernel":"out/new-kernel.elf"}}'
```

Staging keeps the VM running. The supported image names are `kernel`, `owner`,
`disk`, `network` and `hw`. Omitted roles reuse the confirmed release. For a
separate build host, pack the complete release, transfer its directory to the
KVM host, then stage it. The destination reuses blocks it already has.

```sh
"$organic" node os-pack '{"bundle":"out/release","images":{"kernel":"out/new-kernel.elf"}}'
"$organic" node os-stage '{"dir":".zig-cache/local-infra/cluster-1","bundle":"out/release"}'
```

Quiesce application writes before switching. Use the exact `version` and
`generation` returned by staging. The following generation numbers are examples.

```sh
"$organic" node os-switch '{"dir":".zig-cache/local-infra/cluster-1","version":"<64 hex characters>","generation":1}'
"$organic" node os-status '{"dir":".zig-cache/local-infra/cluster-1"}'
"$organic" node os-rollback '{"dir":".zig-cache/local-infra/cluster-1","generation":4}'
```

Switch returns an attempt ID. Wait for `stage=ready`, `result=confirmed` and
the requested hash in both `running` and `stable`. Manual rollback uses the
current status generation and tests the previous version again. A failed trial
returns to the confirmed version and reports the reason in `result`. The
supervisor checks the QEMU instance UUID, signed RVS1 status, node identity,
required running sets, cluster and script readiness and HTTP `/hw`. Bare nodes
bootstrap Detonation at each start. The default deadline is 60 seconds including
a 10-second health window. The CLI can disconnect after the request.

### Storage and trust

The Linux host owns `<node>/boot/`. Two checksummed 4 KiB OS index files select
immutable BootBlocks. Each BootBlock carries its own success flag and a list of
start hashes. This profile uses one start manifest. Its hash identifies a release
even after confirmation changes the BootBlock hash. The manifest describes ELF
and MCB images as lists of SHA-256 blocks up to 1 MiB with Buddy-compatible
padding. This is a local file store separate from guest Buddy and the EFI
`PROGRAMS.BDY` image. The guest retains its raw disk, seed and port across boots.
The supervisor pauses vCPUs and flushes the host disk before switching. It cannot
drain application transactions or reverse data migrations. Only install versions
with mutually compatible persistent formats. Old blocks are retained.

By default the host account is trusted to supply images. To require signed
updates, set `bootPublisher` in the topology to an Ed25519 public PEM path at
first provisioning, or pass `--publisher path.pem` to `serve`. Use `sign_key`
in `os-pack` with the corresponding private PEM on the build host. This option
requires Python's `cryptography` package. The initial local release is trusted,
and subsequent releases must have a valid signature over the start manifest
hash. Keep the signing key off the node. Commands operate locally on the KVM
host with the node owner's permissions.

Run the model tests and the disposable Organic/KVM integration test with

```sh
python3 platform/revolution/tools/test_boot_update.py
python3 platform/revolution/tools/qemu_os_update_test.py --port 19254
```
