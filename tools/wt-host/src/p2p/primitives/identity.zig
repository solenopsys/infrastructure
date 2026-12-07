//! WT peer identity types and Cap’n Proto public-key representation.

const std = @import("std");
const pid = @import("peer_id.zig");

pub const PeerId = pid.PeerId;
pub const PublicKey = pid.PublicKey;
pub const ParseError = pid.ParseError;

test "PeerId random bytes round trip" {
    const id = try PeerId.random();
    var buf: [128]u8 = undefined;
    const wire = try id.toBytes(&buf);
    const id2 = try PeerId.fromBytes(wire);
    try std.testing.expect(id.eql(&id2));
}

test "WT peer ID text and byte round trips" {
    const a = std.testing.allocator;
    const id = try PeerId.random();
    var text_buf: [96]u8 = undefined;
    const text = try id.toBase58(&text_buf);
    const parsed = try PeerId.fromString(a, text);
    try std.testing.expect(id.eql(&parsed));
}
