//! WT TLS identity material for WT's native QUIC/TLS 1.3 stack.

const std = @import("std");
const peer_id = @import("../primitives/peer_id.zig");
const keypair = @import("../primitives/keypair.zig");
const cert = @import("tls_identity_cert.zig");
const tls_identity = @import("tls_identity.zig");
const tls13 = @import("wt-core").tls13;
const sys = @import("wt-platform");
const EcdsaP256 = std.crypto.sign.ecdsa.EcdsaP256Sha256;

pub const Error = error{InvalidPeerCertificate} || std.mem.Allocator.Error || keypair.PeerIdFromKeyPairError;

const Signer = struct { key: keypair.KeyPair };

pub const Identity = struct {
    allocator: std.mem.Allocator,
    generated: cert.GeneratedCertificate,
    cert_private_key: [32]u8,
    chain: [][]const u8,
    peer_id: peer_id.PeerId,

    pub fn init(allocator: std.mem.Allocator, host_key: keypair.KeyPair) !Identity {
        var seed: [32]u8 = undefined;
        sys.randomBytes(&seed);
        var signer: Signer = .{ .key = host_key };
        const generated = try cert.generate(allocator, .{
            .host_identity = hostIdentity(&signer),
            .not_before_sec = cert.wt_not_before_sec,
            .not_after_sec = cert.wt_not_after_sec,
            .cert_key_seed = seed,
        });
        const cert_keypair = EcdsaP256.KeyPair.generateDeterministic(generated.cert_key_seed) catch {
            var g = generated;
            g.deinit(allocator);
            return error.InvalidPeerCertificate;
        };
        errdefer {
            var g = generated;
            g.deinit(allocator);
        }
        const chain = try allocator.alloc([]const u8, 1);
        errdefer allocator.free(chain);
        chain[0] = generated.cert_der;
        return .{
            .allocator = allocator,
            .generated = generated,
            .cert_private_key = cert_keypair.secret_key.toBytes(),
            .chain = chain,
            .peer_id = try keypair.peerIdFromKeyPair(allocator, host_key),
        };
    }

    pub fn deinit(self: *Identity) void {
        self.allocator.free(self.chain);
        self.generated.deinit(self.allocator);
        self.* = undefined;
    }

    /// Server identity. Requires mutual TLS, then authenticates the client's
    /// self-signed WT certificate through the TLS verifier callback.
    pub fn serverTlsConfig(self: *const Identity) tls13.TlsConfig {
        return .{
            .cert_chain_der = self.chain,
            .private_key_bytes = &self.cert_private_key,
            .private_key_algorithm = .ecdsa_p256_sha256,
            .alpn = &.{tls_identity.quic_application_layer_protocol},
            .client_auth = &wt_client_auth,
        };
    }

    /// Client identity and server-certificate verifier for WT QUIC.
    pub fn clientTlsConfig(self: *const Identity) tls13.TlsConfig {
        return .{
            .cert_chain_der = &.{},
            .private_key_bytes = &.{},
            .alpn = &.{tls_identity.quic_application_layer_protocol},
            .client_certificate = .{
                .cert_chain_der = self.chain,
                .private_key_bytes = &self.cert_private_key,
                .private_key_algorithm = .ecdsa_p256_sha256,
            },
            .peer_certificate_verifier = verifyPeerLeaf,
        };
    }

    pub fn verifyPeerId(_: *const Identity, der: []const u8) Error!peer_id.PeerId {
        return tls_identity.peerIdFromVerifiedCertificate(
            std.heap.page_allocator,
            der,
            sys.realtimeSeconds(),
        ) catch return error.InvalidPeerCertificate;
    }
};

const wt_client_auth: tls13.ClientAuth = .{
    .ca_bundle = null,
    .mode = .required,
    .peer_certificate_verifier = verifyPeerLeaf,
};

fn verifyPeerLeaf(der: []const u8) bool {
    _ = tls_identity.peerIdFromVerifiedCertificate(
        std.heap.page_allocator,
        der,
        sys.realtimeSeconds(),
    ) catch return false;
    return true;
}

fn hostIdentity(signer: *Signer) cert.HostIdentityKey {
    return switch (signer.key) {
        .ed25519 => |kp| .{ .ed25519 = .{
            .public_key_bytes = kp.public_key.toBytes(),
            .sign = signEd25519,
            .sign_ctx = signer,
        } },
        .secp256k1 => |kp| .{ .secp256k1 = .{
            .public_key_sec1_compressed = kp.public_key.toCompressedSec1(),
            .sign = signSecp256k1,
            .sign_ctx = signer,
        } },
    };
}

fn signEd25519(ctx: ?*anyopaque, message: []const u8, out: *[64]u8) anyerror!void {
    const signer: *Signer = @ptrCast(@alignCast(ctx.?));
    const kp = switch (signer.key) {
        .ed25519 => |ed| ed,
        else => return error.WrongKeyType,
    };
    const signature = try kp.sign(message, null);
    out.* = signature.toBytes();
}

fn signSecp256k1(ctx: ?*anyopaque, message: []const u8, out: []u8, out_len: *usize) anyerror!void {
    const signer: *Signer = @ptrCast(@alignCast(ctx.?));
    const kp = switch (signer.key) {
        .secp256k1 => |secp| secp,
        else => return error.WrongKeyType,
    };
    out_len.* = try cert.signSecp256k1LowSDer(kp, message, out);
}

test "WT TLS identity generates and verifies native QUIC certificate" {
    const a = std.testing.allocator;
    const seed: [32]u8 = @splat(0x42);
    const host_key = keypair.KeyPair{ .ed25519 = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(seed) };
    var identity = try Identity.init(a, host_key);
    defer identity.deinit();

    const derived = try identity.verifyPeerId(identity.generated.cert_der);
    try std.testing.expect(identity.peer_id.eql(&derived));
    const tls = @import("wt-core").tls13;
    try std.testing.expect(try tls.keyMatchesCertificate(.{
        .bytes = &identity.cert_private_key,
        .algorithm = .ecdsa_p256_sha256,
    }, identity.generated.cert_der));

    const client = identity.clientTlsConfig();
    try std.testing.expectEqualStrings("wtp2p", client.alpn[0]);
    try std.testing.expect(client.client_certificate != null);
    const server = identity.serverTlsConfig();
    try std.testing.expect(server.client_auth != null);

    const server_hs = try a.create(tls.Tls13Handshake);
    defer a.destroy(server_hs);
    const client_hs = try a.create(tls.Tls13Handshake);
    defer a.destroy(client_hs);
    tls.Tls13Handshake.initServerInto(server_hs, server, .{});
    server_hs.allocator = a;
    defer server_hs.deinit();
    tls.Tls13Handshake.initClientInto(client_hs, client, .{});
    client_hs.allocator = a;
    defer client_hs.deinit();

    var client_done = false;
    var server_done = false;
    var steps: usize = 0;
    while ((!client_done or !server_done) and steps < 100) : (steps += 1) {
        if (!client_done) switch (try client_hs.step()) {
            .send_data => |sent| server_hs.provideData(sent.data),
            .complete => client_done = true,
            else => {},
        };
        if (!server_done) switch (try server_hs.step()) {
            .send_data => |sent| client_hs.provideData(sent.data),
            .complete => server_done = true,
            else => {},
        };
    }
    try std.testing.expect(client_done and server_done);
    const server_peer_id = try identity.verifyPeerId(client_hs.peerCertificate().?);
    const client_peer_id = try identity.verifyPeerId(server_hs.peerCertificate().?);
    try std.testing.expect(identity.peer_id.eql(&server_peer_id));
    try std.testing.expect(identity.peer_id.eql(&client_peer_id));
}
