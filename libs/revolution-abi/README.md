# Revolution ABI

Shared Zig contracts for the Revolution runtime and its consumers, independent of the kernel and storage implementations.

`root.zig` exposes the package types; `hal.zig`, `owner.zig`, `reactor.zig`, and `ipc.zig` define platform, ownership, reactor, and message interfaces. The build registers the `revolution-abi` Zig module.
