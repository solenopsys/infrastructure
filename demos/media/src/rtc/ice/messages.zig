const std = @import("std");
const stun = @import("../stun/stun.zig");
const ice = @import("ice.zig");

const IpAddress = std.Io.net.IpAddress;

pub const StunRequest = struct {
    tx_id: [12]u8 = @splat(0),
    username: []const u8 = &.{},
    ice_controlled: ?u64 = null,
    ice_controlling: ?u64 = null,
    use_candidate: bool = false,
    priority: u32 = 0,
};

pub const BindingRequestConfig = struct {
    tx_id: [12]u8,
    username: []const u8,
    remote_username: []const u8,
    remote_password: []const u8,
    use_candidate: bool,
    role: ice.Role,
    tie_breaker: u64,
};

pub fn buildAuthenticatedBindingRequest(buffer: []u8, config: BindingRequestConfig) error{WriteFailed}![]const u8 {
    var w = stun.Writer.init(buffer, .{ .password = config.remote_password });
    try w.writeHeader(.{
        .message_type = .fromClassAndMethod(.request, .binding),
        .transaction_id = config.tx_id,
    });

    var username = [_][]const u8{ config.remote_username, ":", config.username };
    try w.writeRaw(.username, &username);
    try w.writeAttribute(.{ .priority = ice.CandidateType.prflx.priority() });
    const role_attribute: stun.Attribute = switch (config.role) {
        .controlled => .{ .ice_controlled = config.tie_breaker },
        .controlling => .{ .ice_controlling = config.tie_breaker },
    };
    if (config.use_candidate) try w.writeAttribute(.use_candidate);
    try w.writeAttribute(role_attribute);
    try w.writeAttribute(.{ .message_integrity = &.{} });
    try w.writeAttribute(.fingerprint);

    return w.final();
}

pub const AuthError = error{ BadRequest, Unauthorized };

pub fn validateConsentFreshnessRequest(msg: *const stun.Message, credentials: ice.Credentials) !void {
    var it = msg.iterateAttributes(credentials.password);
    var auth: Auth = .{};
    var has_fingerprint = false;

    while (try auth.next(&it)) |attribute| switch (attribute) {
        .fingerprint => has_fingerprint = true,
        else => {},
    };

    try auth.check(credentials.username);
    if (!has_fingerprint) return error.InvalidStunMessage;
}

pub fn parseAndValidateStunRequest(
    msg: *const stun.Message,
    credentials: ice.Credentials,
    role: ice.Role,
    tie_breaker: u64,
) !StunRequest {
    var it = msg.iterateAttributes(credentials.password);
    var auth: Auth = .{};
    var has_fingerprint = false;
    var stun_request: StunRequest = .{};

    while (try auth.next(&it)) |attribute| switch (attribute) {
        .username => |u| stun_request.username = u,
        .ice_controlled => |v| stun_request.ice_controlled = v,
        .ice_controlling => |v| stun_request.ice_controlling = v,
        .use_candidate => stun_request.use_candidate = true,
        .priority => |p| stun_request.priority = p,
        .fingerprint => has_fingerprint = true,
        else => {},
    };

    try auth.check(credentials.username);
    if (!has_fingerprint)
        return error.InvalidStunMessage;
    if (stun_request.ice_controlling == null and stun_request.ice_controlled == null or
        stun_request.ice_controlling != null and stun_request.ice_controlled != null)
        return error.InvalidStunMessage;

    if (stun_request.ice_controlled != null and role == .controlled) {
        if (tie_breaker >= stun_request.ice_controlled.?)
            return error.SwitchRole
        else
            return error.RoleConflict;
    }

    if (stun_request.ice_controlling != null and role == .controlling) {
        if (tie_breaker >= stun_request.ice_controlling.?)
            return error.RoleConflict
        else
            return error.SwitchRole;
    }

    if (stun_request.use_candidate and role == .controlling)
        return error.InvalidStunMessage;

    return stun_request;
}

pub fn parseAndValidateStunResponse(msg: *const stun.Message, pass: []const u8) !IpAddress {
    var it = msg.iterateAttributes(pass);
    var has_fingerprint: bool = false;
    var has_message_integrity = false;
    var maybe_addr: ?IpAddress = null;

    while (try it.next()) |attribute| switch (attribute) {
        .xor_mapped_address => |value| maybe_addr = value,
        .fingerprint => has_fingerprint = true,
        .message_integrity => has_message_integrity = true,
        else => {},
    };

    if (!has_fingerprint or !has_message_integrity) return error.InvalidStunMessage;
    return if (maybe_addr) |addr| addr else error.MissingMappedAddress;
}

pub fn buildSuccessResponse(tx_id: [12]u8, password: []const u8, from: *const IpAddress, buffer: []u8) stun.Writer.Error![]const u8 {
    var w = stun.Writer.init(buffer, .{ .password = password });
    try w.writeHeader(.{
        .message_type = .fromClassAndMethod(.success_response, .binding),
        .transaction_id = tx_id,
    });
    try w.writeAttribute(.{ .xor_mapped_address = from.* });
    try w.writeAttribute(.{ .message_integrity = &.{} });
    try w.writeAttribute(.fingerprint);
    return w.final();
}

pub fn buildRoleConflictErrorMessage(transaction_id: [12]u8, pwd: []const u8, buffer: []u8) stun.Writer.Error![]const u8 {
    var w = stun.Writer.init(buffer, .{ .password = pwd });
    try w.writeHeader(.{
        .message_type = .fromClassAndMethod(.error_response, .binding),
        .transaction_id = transaction_id,
    });
    try w.writeAttribute(.{ .error_code = .{ .code = .role_conflict, .reason = "Role conflict" } });
    try w.writeAttribute(.{ .message_integrity = &.{} });
    try w.writeAttribute(.fingerprint);
    return w.final();
}

pub fn buildAuthErrorResponse(tx_id: [12]u8, err: AuthError, buffer: []u8) stun.Writer.Error![]const u8 {
    var w = stun.Writer.init(buffer, .{});
    try w.writeHeader(.{
        .message_type = .fromClassAndMethod(.error_response, .binding),
        .transaction_id = tx_id,
    });
    try w.writeAttribute(.{ .error_code = switch (err) {
        error.BadRequest => .{ .code = .bad_request, .reason = "Bad Request" },
        error.Unauthorized => .{ .code = .unauthorized, .reason = "Unauthorized" },
    } });
    try w.writeAttribute(.fingerprint);
    return w.final();
}

pub fn getMappedAddress(resp: []const u8, tx_id: [12]u8) !IpAddress {
    const msg = try stun.Message.parse(resp);
    if (!std.mem.eql(u8, &msg.header.transaction_id, &tx_id)) return error.TransactionIdMismatch;

    switch (msg.header.message_type.class()) {
        .success_response => {
            var it = msg.iterateAttributes(&.{});
            while (try it.next()) |attr| switch (attr) {
                .mapped_address, .xor_mapped_address => |addr| return addr,
                else => {},
            };

            return error.MissingMappedAddress;
        },
        else => return error.InvalidStunMessage,
    }
}

const Auth = struct {
    username: ?[]const u8 = null,
    has_message_integrity: bool = false,
    integrity_failed: bool = false,

    fn next(auth: *Auth, it: *stun.AttributeIterator) !?stun.Attribute {
        const attribute = it.next() catch |err| switch (err) {
            error.MessageIntegrityCheckFailed => {
                auth.has_message_integrity = true;
                auth.integrity_failed = true;
                return null;
            },
            else => |e| return e,
        } orelse return null;

        switch (attribute) {
            .username => |u| auth.username = u,
            .message_integrity => auth.has_message_integrity = true,
            else => {},
        }
        return attribute;
    }

    /// RFC 5389 §10.1.2 checks in order. The username is valid if it is `<local ufrag>:<remote ufrag>` (RFC 8445 §7.3).
    fn check(auth: *const Auth, local_ufrag: []const u8) AuthError!void {
        const username = auth.username orelse return error.BadRequest;
        if (!auth.has_message_integrity) return error.BadRequest;

        const separator = std.mem.findScalar(u8, username, ':') orelse return error.Unauthorized;
        if (!std.mem.eql(u8, username[0..separator], local_ufrag)) return error.Unauthorized;
        if (auth.integrity_failed) return error.Unauthorized;
    }
};
