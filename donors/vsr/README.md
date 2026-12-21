# VSR

A TigerBeetle-derived Viewstamped Replication engine used to replicate application commands. Detonation includes an optional VSR and Behemoth integration.

The package supports a QUIC transport adapter. Its storage and recovery internals still retain TigerBeetle layout assumptions, and application snapshot data is recovered by the embedding application.

From this directory, run:

```sh
zig build test -Dwith_quic=false  # library tests
zig build test-replica           # quorum and recovery simulations
```
