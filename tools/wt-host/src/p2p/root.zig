//! WT P2P protocol engines and identity primitives.
//! WT owns transport integration; protocol engines accept stream/dial callbacks.

pub const autonat = @import("protocols/autonat/root.zig");
pub const dcutr = @import("protocols/dcutr/root.zig");
pub const relay = @import("protocols/relay/root.zig");
pub const identify = @import("protocols/identify/identify.zig");
pub const gossipsub = @import("protocols/gossipsub/root.zig");
pub const identity = @import("primitives/identity.zig");
pub const keypair = @import("primitives/keypair.zig");
pub const security = struct {
    pub const tls_identity = @import("security/tls_identity.zig");
    pub const tls_identity_cert = @import("security/tls_identity_cert.zig");
};
pub const transport = struct {
    pub const quic = @import("transport/quic.zig");
};

pub const Identify = identify.Identify;
pub const PeerId = identity.PeerId;
pub const KeyPair = keypair.KeyPair;
pub const Gossipsub = gossipsub.Gossipsub;
