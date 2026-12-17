//! Boundary admission control for Membrane Gates.
//!
//! Filters unauthorized, malformed, and flooding requests at the Membrane ring
//! so noise and abusive traffic never reach the Citadel (Expansion / Evolution).
const std = @import("std");
const t = @import("types.zig");

pub const Decision = enum(u8) {
    allow,
    deny_auth,
    deny_rate_limit,
    deny_visibility,
    deny_invalid,
};

pub const RequestMeta = struct {
    client_id: t.ClientId,
    account: t.AccountId = 0,
    token: ?t.AuthToken = null,
    is_public_read: bool = false,
};

const RateWindow = struct {
    window_start_ms: u64 = 0,
    count: u32 = 0,
};

pub const AdmissionController = struct {
    allocator: std.mem.Allocator,
    policy: t.GatePolicy,
    valid_tokens: std.ArrayList(t.AuthToken) = .empty,
    windows: std.AutoHashMapUnmanaged(t.ClientId, RateWindow) = .empty,
    admitted: u64 = 0,
    rejected_auth: u64 = 0,
    rejected_rate_limit: u64 = 0,
    rejected_visibility: u64 = 0,
    rejected_invalid: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, policy: t.GatePolicy) AdmissionController {
        return .{
            .allocator = allocator,
            .policy = policy,
        };
    }

    pub fn deinit(self: *AdmissionController) void {
        self.valid_tokens.deinit(self.allocator);
        self.windows.deinit(self.allocator);
    }

    pub fn addToken(self: *AdmissionController, token: t.AuthToken) !void {
        for (self.valid_tokens.items) |existing| {
            if (std.crypto.timing_safe.eql(t.AuthToken, existing, token)) return;
        }
        try self.valid_tokens.append(self.allocator, token);
    }

    pub fn revokeToken(self: *AdmissionController, token: t.AuthToken) bool {
        for (self.valid_tokens.items, 0..) |existing, i| {
            if (std.crypto.timing_safe.eql(t.AuthToken, existing, token)) {
                _ = self.valid_tokens.swapRemove(i);
                return true;
            }
        }
        return false;
    }

    pub fn isTokenValid(self: *const AdmissionController, token: t.AuthToken) bool {
        var matched = false;
        for (self.valid_tokens.items) |existing| {
            if (std.crypto.timing_safe.eql(t.AuthToken, existing, token)) {
                matched = true;
            }
        }
        return matched;
    }

    pub fn checkVisibility(
        self: *AdmissionController,
        visibility: t.VisibilityPolicy,
        requester_account: t.AccountId,
        block_owner: t.AccountId,
        requester_region: t.RegionId,
        origin_region: t.RegionId,
    ) Decision {
        const ok = switch (visibility) {
            .public_global => true,
            .regional_only => requester_region == origin_region,
            .private_owner => requester_account != 0 and requester_account == block_owner,
        };
        if (!ok) {
            self.rejected_visibility += 1;
            return .deny_visibility;
        }
        return .allow;
    }

    /// Evaluate authentication and per-client rate limiting at `now_ms`.
    pub fn admit(self: *AdmissionController, req: RequestMeta, now_ms: u64) !Decision {
        if (req.client_id == 0) {
            self.rejected_invalid += 1;
            return .deny_invalid;
        }

        // Public block reads may pass without a token if permitted; all other calls require valid auth.
        if (self.policy.require_auth and !req.is_public_read) {
            const tok = req.token orelse {
                self.rejected_auth += 1;
                return .deny_auth;
            };
            if (!self.isTokenValid(tok)) {
                self.rejected_auth += 1;
                return .deny_auth;
            }
        }

        // Per-client sliding/fixed window rate limit.
        const gop = try self.windows.getOrPut(self.allocator, req.client_id);
        if (!gop.found_existing or now_ms >= gop.value_ptr.window_start_ms + self.policy.rate_window_ms) {
            gop.value_ptr.* = .{ .window_start_ms = now_ms, .count = 0 };
        }
        if (gop.value_ptr.count >= self.policy.max_requests_per_window) {
            self.rejected_rate_limit += 1;
            return .deny_rate_limit;
        }
        gop.value_ptr.count += 1;
        self.admitted += 1;
        return .allow;
    }
};

test "AdmissionController enforces auth tokens, rate limits, and visibility policies" {
    const allocator = std.testing.allocator;
    var adm = AdmissionController.init(allocator, .{
        .max_requests_per_window = 2,
        .rate_window_ms = 1000,
        .require_auth = true,
    });
    defer adm.deinit();

    const good_tok = t.deriveGateId("cluster-secret-token");
    const bad_tok = t.deriveGateId("wrong-token");
    try adm.addToken(good_tok);

    // Invalid client_id=0
    try std.testing.expectEqual(Decision.deny_invalid, try adm.admit(.{ .client_id = 0, .token = good_tok }, 100));

    // Unauthorized control-plane call denied
    try std.testing.expectEqual(Decision.deny_auth, try adm.admit(.{ .client_id = 1, .token = null }, 100));
    try std.testing.expectEqual(Decision.deny_auth, try adm.admit(.{ .client_id = 1, .token = bad_tok }, 100));

    // Valid token admitted up to window limit (2), 3rd request rate-limited
    try std.testing.expectEqual(Decision.allow, try adm.admit(.{ .client_id = 1, .token = good_tok }, 100));
    try std.testing.expectEqual(Decision.allow, try adm.admit(.{ .client_id = 1, .token = good_tok }, 200));
    try std.testing.expectEqual(Decision.deny_rate_limit, try adm.admit(.{ .client_id = 1, .token = good_tok }, 300));

    // Next window resets quota
    try std.testing.expectEqual(Decision.allow, try adm.admit(.{ .client_id = 1, .token = good_tok }, 1200));

    // Public read passes without token
    try std.testing.expectEqual(Decision.allow, try adm.admit(.{ .client_id = 2, .is_public_read = true }, 100));

    // Visibility checks
    try std.testing.expectEqual(Decision.allow, adm.checkVisibility(.public_global, 0, 99, 2, 1));
    try std.testing.expectEqual(Decision.deny_visibility, adm.checkVisibility(.regional_only, 0, 99, 2, 1));
    try std.testing.expectEqual(Decision.allow, adm.checkVisibility(.regional_only, 0, 99, 1, 1));
    try std.testing.expectEqual(Decision.deny_visibility, adm.checkVisibility(.private_owner, 50, 99, 1, 1));
    try std.testing.expectEqual(Decision.allow, adm.checkVisibility(.private_owner, 99, 99, 1, 1));
}
