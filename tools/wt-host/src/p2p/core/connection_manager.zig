//! Peer ID map context shared by the WT gossipsub state machine.

const std = @import("std");
const identity = @import("../primitives/identity.zig");

pub const PeerIdContext = struct {
    pub fn hash(_: PeerIdContext, key: identity.PeerId) u64 {
        var buf: [128]u8 = undefined;
        const bytes = key.toBytes(&buf) catch return 0;
        return std.hash.Wyhash.hash(0, bytes);
    }

    pub fn eql(_: PeerIdContext, a: identity.PeerId, b: identity.PeerId) bool {
        return a.eql(&b);
    }
};
