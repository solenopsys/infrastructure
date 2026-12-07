# WT P2P

WT owns the P2P wire format in `schema/p2p.capnp`. `schema/generate_zig.py`
invokes `capnp compile` and regenerates `schema/generated.zig`, which supplies
the struct layouts used by the Zig codecs. Frames use WT's unsigned-varint
length prefix where the transport needs message boundaries.

The implementation keeps WT's native QUIC and TLS stack. Its custom TLS
identity extension, `wtp2p` ALPN, and `/wt/p2p/...` protocol IDs are owned by
WT. The transport negotiator selects a WT protocol on a QUIC stream; it does
not implement an external protocol handshake.

## Included P2P features

- AutoNAT v1/v2 reachability probes and policy.
- DCUtR coordination for direct QUIC dialing.
- Circuit relay reservations, forwarding, and vouchers.
- Identify metadata and signed peer records.
- WT peer IDs and keypair parsing.
- Gossipsub message exchange, scoring, and message cache.

Protocol engines expose stream and dial callbacks for WT's host/runtime to
implement. Applications dispatch negotiated WT protocol IDs to the matching
engine and drive its stream loops. Same-port direct dialing is available for
DCUtR; the host/runtime supplies connection coordination and relay forwarding.

The P2P implementation retains local adaptations from the imported source
checkout. Its applicable license notices remain under `LICENSES/`.
