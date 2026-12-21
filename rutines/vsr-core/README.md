# VSR Core

Small, application-neutral replicated command log for Detonation.

This is an experimental implementation, not yet a replacement for the VSR used
by Detonation. It does not preserve TigerBeetle wire or disk compatibility.

## Initial contract

- Fixed membership of one or three replicas; three replicas require two votes.
- Commands have a bounded opaque payload and a monotonically increasing log
  index. The application owns command validation and state.
- A command may be acknowledged only after it is durable on a quorum and
  committed in log order. Application recovery must fence reads until its
  state reaches the recovered commit watermark.
- The transport is supplied by the host. The core emits and accepts bounded
  protocol frames; it does not own sockets or platform I/O.
- Leadership is elected from the configured membership. A minority partition
  cannot commit. Client retries need a durable request identity and reply cache;
  this is not implemented yet.

These are the first requirements inferred from Detonation's three-node QEMU
scenario and embedded adapter. Before switching Detonation, tests must also
cover lost replies, reordered/dropped packets, torn journal writes, restart,
and the existing application recovery contract.

## Current implementation and limitations

`consensus.zig` implements leader election and replication over host callbacks.
`journal.zig` and `store.zig` persist log changes and votes. `wire.zig` provides
a bounded frame format and `replica.zig` binds the pieces together. Run the
simulation and storage tests with `zig build test`.

The journal has a fixed capacity and does not compact. It fails closed on a torn
record rather than repairing it. The first record identifies the cluster and
replica; an empty region is initialized only when formatting is requested.
Messaging sends requests over host-provided transport and retries using stable
request identifiers. There is no snapshot installation or journal compaction.
The application is responsible for fencing reads while its committed state is
replayed. The existing tests do not establish safety under arbitrary failures.
Do not deploy this implementation or use it for production data.

Application callback results are stored locally after applying a committed
command; request identities are reconstructed from the journal after restart.
