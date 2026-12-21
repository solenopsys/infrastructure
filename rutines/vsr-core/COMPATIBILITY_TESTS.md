# Detonation VSR compatibility tests

Run `zig build test-baseline` for the donor and `zig build test-contract` for
both implementations. The shared scenarios are in `tests/contract.zig`.
They currently cover failover and full restart, minority and majority behavior,
catch-up, repeated and reordered frames, packet loss, and a lost client reply.
The new-engine adapter sends commands and replies through the same simulated
message queue as replica traffic. It checks retry after losing a reply, including
a leader crash after commit. Actual Revolution and QEMU integration need a
separate end-to-end check.

`platform/detonation`: `zig build test-vsr-core-kv -Dvsr-kv=true` also runs
the new core with the real Behemoth application on one and three in-memory
devices. It checks failover, a minority write, catch-up, and restart. It does
not exercise the guest messaging path or the QEMU image.

This suite is incomplete as an integration gate: it still needs crash injection
at durable write and flush boundaries, recovery of an application behind the
committed log, stale leaders and conflicting log tails, client retry across a
leader change, exhaustion and compaction, and the Detonation/QEMU integration
tests. No finite test suite proves consensus correctness; protocol review and
fault simulation are also required.

The current implementation is the characterization baseline. Run these
scenarios against `rutines/vsr` first, then run the same scenarios against
`rutines/vsr-core` through the same adapter contract.

## Existing baseline coverage

- `platform/detonation test-vsr-kv`: three in-memory replicas, client
  registration, ordered command commits, application replay, leader loss,
  retry after a lost reply, and recovery after restarting the old primary.
- `platform/detonation qemu-vsr-kv-test`: three guests on persistent disks,
  primary crash, quorum PUT/GET, failover, restart, catch-up, and a second cold
  restart after catch-up.
- The rest of `replicated_kv_test.zig` checks that application state remains
  intact across replay and restart. These are part of the adapter acceptance
  suite even though they are not consensus tests.

## Required additions to the shared harness

- Stop one replica before a command: the remaining two may commit.
- Stop two replicas: a write must time out or remain unacknowledged; restarting
  a replica must not reveal an acknowledged but non-quorum command.
- Drop the reply after commit and retry the same client request identifier:
  return the same operation/result and apply exactly once.
- Reorder and duplicate protocol frames; committed application order remains
  a strict prefix with no duplicate application.
- Cut persistence at each journal write/flush boundary and reopen: recovery
  accepts either the prior durable prefix or the complete new record, never a
  torn or fabricated command.
- Restart each replica independently and restart all replicas from their own
  disks; committed state and operation numbers remain identical.

The adapter must expose only operations the application needs: submit an
opaque bounded command, receive its committed operation/result, read the
applied operation, tick, and exchange protocol frames. The consensus tests
must not depend on Behemoth internals.
