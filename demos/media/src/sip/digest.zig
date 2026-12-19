const std = @import("std");
pub const AuthCreds = struct {
    username: []const u8,
    password: []const u8,
};
const DigestChallenge = struct {
    realm: []const u8 = "",
    nonce: []const u8 = "",
    opaque_val: ?[]const u8 = null,
    qop_auth: bool = false,
    algorithm_md5: bool = true,
};

fn parseDigestChallenge(header: []const u8) !DigestChallenge {
    const digest_start = std.mem.indexOf(u8, header, "Digest") orelse return error.NotDigestChallenge;
    var challenge = DigestChallenge{};
    var it = std.mem.splitScalar(u8, header[digest_start + "Digest".len ..], ',');
    while (it.next()) |raw_param| {
        const param = std.mem.trim(u8, raw_param, " \t");
        const eq = std.mem.indexOfScalar(u8, param, '=') orelse continue;
        const name = std.mem.trim(u8, param[0..eq], " \t");
        const value = std.mem.trim(u8, param[eq + 1 ..], " \t\"");
        if (std.ascii.eqlIgnoreCase(name, "realm")) {
            challenge.realm = value;
        } else if (std.ascii.eqlIgnoreCase(name, "nonce")) {
            challenge.nonce = value;
        } else if (std.ascii.eqlIgnoreCase(name, "opaque")) {
            challenge.opaque_val = value;
        } else if (std.ascii.eqlIgnoreCase(name, "qop")) {
            // qop may be a list ("auth,auth-int") — we only ever do "auth".
            var qit = std.mem.splitScalar(u8, value, ',');
            while (qit.next()) |q| {
                if (std.ascii.eqlIgnoreCase(std.mem.trim(u8, q, " \t\""), "auth")) challenge.qop_auth = true;
            }
        } else if (std.ascii.eqlIgnoreCase(name, "algorithm")) {
            challenge.algorithm_md5 = std.ascii.eqlIgnoreCase(value, "md5");
        }
    }
    if (challenge.nonce.len == 0 or challenge.realm.len == 0) return error.DigestChallengeIncomplete;
    if (!challenge.algorithm_md5) return error.DigestAlgorithmUnsupported;
    return challenge;
}

fn md5Hex(input: []const u8) [32]u8 {
    var digest: [16]u8 = undefined;
    std.crypto.hash.Md5.hash(input, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

/// response = MD5(HA1:nonce:HA2) or, with qop=auth,
/// MD5(HA1:nonce:nc:cnonce:auth:HA2) per RFC 2617.
fn computeDigestResponse(
    allocator: std.mem.Allocator,
    creds: AuthCreds,
    challenge: DigestChallenge,
    method: []const u8,
    uri: []const u8,
    cnonce: []const u8,
    nc: []const u8,
) ![32]u8 {
    const ha1_input = try std.fmt.allocPrint(allocator, "{s}:{s}:{s}", .{ creds.username, challenge.realm, creds.password });
    defer allocator.free(ha1_input);
    const ha1 = md5Hex(ha1_input);

    const ha2_input = try std.fmt.allocPrint(allocator, "{s}:{s}", .{ method, uri });
    defer allocator.free(ha2_input);
    const ha2 = md5Hex(ha2_input);

    const response_input = if (challenge.qop_auth)
        try std.fmt.allocPrint(allocator, "{s}:{s}:{s}:{s}:auth:{s}", .{ ha1, challenge.nonce, nc, cnonce, ha2 })
    else
        try std.fmt.allocPrint(allocator, "{s}:{s}:{s}", .{ ha1, challenge.nonce, ha2 });
    defer allocator.free(response_input);
    return md5Hex(response_input);
}

/// Build the full "(Proxy-)Authorization: Digest ..." header line (no CRLF).
pub fn buildAuthorizationHeader(
    random: std.Random,
    allocator: std.mem.Allocator,
    challenge_header: []const u8,
    creds: AuthCreds,
    method: []const u8,
    uri: []const u8,
    proxy: bool,
) ![]u8 {
    const challenge = try parseDigestChallenge(challenge_header);

    var cnonce_bytes: [4]u8 = undefined;
    random.bytes(&cnonce_bytes);
    const cnonce_hex = std.fmt.bytesToHex(cnonce_bytes, .lower);
    const nc = "00000001";

    const response = try computeDigestResponse(allocator, creds, challenge, method, uri, &cnonce_hex, nc);

    var out = try std.ArrayList(u8).initCapacity(allocator, 512);
    errdefer out.deinit(allocator);

    const base = try std.fmt.allocPrint(
        allocator,
        "{s}: Digest username=\"{s}\", realm=\"{s}\", nonce=\"{s}\", uri=\"{s}\", response=\"{s}\", algorithm=MD5",
        .{ if (proxy) "Proxy-Authorization" else "Authorization", creds.username, challenge.realm, challenge.nonce, uri, response },
    );
    defer allocator.free(base);
    try out.appendSlice(allocator, base);

    if (challenge.qop_auth) {
        const qop_part = try std.fmt.allocPrint(allocator, ", qop=auth, nc={s}, cnonce=\"{s}\"", .{ nc, cnonce_hex });
        defer allocator.free(qop_part);
        try out.appendSlice(allocator, qop_part);
    }
    if (challenge.opaque_val) |op| {
        const opaque_part = try std.fmt.allocPrint(allocator, ", opaque=\"{s}\"", .{op});
        defer allocator.free(opaque_part);
        try out.appendSlice(allocator, opaque_part);
    }

    return out.toOwnedSlice(allocator);
}
