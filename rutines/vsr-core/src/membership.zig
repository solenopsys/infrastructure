const std = @import("std");

/// Fixed membership is provisioned by the host and is identical on all nodes.
pub const Membership = struct {
    count: u8,
    index: u8,

    pub fn init(count: u8, index: u8) !Membership {
        if ((count != 1 and count != 3) or index >= count)
            return error.InvalidClusterMembership;
        return .{ .count = count, .index = index };
    }

    pub fn quorum(self: Membership) u8 {
        return self.count / 2 + 1;
    }

    /// Counts each member once. Bits outside the configured membership are invalid.
    pub fn hasQuorum(self: Membership, votes: u8) bool {
        const valid_mask: u8 = (@as(u8, 1) << @intCast(self.count)) - 1;
        return votes & ~valid_mask == 0 and @popCount(votes) >= self.quorum();
    }
};

test "fixed membership counts distinct votes and rejects nonmembers" {
    const cluster = try Membership.init(3, 0);
    try std.testing.expect(!cluster.hasQuorum(0b001));
    try std.testing.expect(cluster.hasQuorum(0b011));
    try std.testing.expect(cluster.hasQuorum(0b101));
    try std.testing.expect(!cluster.hasQuorum(0b1001));
    const single = try Membership.init(1, 0);
    try std.testing.expect(single.hasQuorum(1));
    try std.testing.expectError(error.InvalidClusterMembership, Membership.init(2, 0));
    try std.testing.expectError(error.InvalidClusterMembership, Membership.init(3, 3));
}
