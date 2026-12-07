# WT protocol core

Zig protocol code shared by the QUIC transport rutine and host adapter. The `wt-core` module exposes the QUIC core and uses a `wt-platform` interface for platform services.

Run `zig build test` from this directory to run the QUIC protocol tests. Zig 0.17.0 is required.
