//! WT peer transport over QUIC for WT's native QUIC event loop.
//!
//! The event-loop handler receives raw QUIC streams only after a TLS 1.3
//! handshake with WT P2P ALPN. `Identity` supplies the mutually-authenticated
//! WT identity certificate; `Negotiator` implements WT protocol negotiation per stream.

const std = @import("std");
const tls_identity = @import("../security/tls_identity.zig");
const quic_identity = @import("../security/quic_identity.zig");
const peer_id = @import("../primitives/peer_id.zig");

pub const Identity = quic_identity.Identity;
pub const alpn = tls_identity.quic_application_layer_protocol;
pub const negotiation_header = "/wt/p2p/1\n";
pub const max_handshake_bytes = 1024;
pub const max_protocol_id_bytes = 255;

pub const Error = error{
    NotWtP2pQuic,
    MissingPeerCertificate,
    InvalidPeerCertificate,
    PeerIdMismatch,
    InvalidProtocolId,
    MalformedNegotiation,
    ProtocolNegotiationTooLarge,
    UnsupportedProtocol,
} || std.mem.Allocator.Error;

/// The authenticated identity for a native WT QUIC session.
pub fn authenticatedPeer(session: anytype) Error!peer_id.PeerId {
    return authenticatedPeerFor(session, null);
}

/// Authenticate a session and ensure it reached the peer named by a dial
/// multiaddr. Call this from a client's `onConnected` callback before using
/// protocol streams.
pub fn authenticatedExpectedPeer(session: anytype, expected: peer_id.PeerId) Error!peer_id.PeerId {
    return authenticatedPeerFor(session, expected);
}

fn authenticatedPeerFor(session: anytype, expected: ?peer_id.PeerId) Error!peer_id.PeerId {
    if (!std.mem.eql(u8, session.alpn(), alpn)) return error.NotWtP2pQuic;
    const der = session.peerCertificate() orelse return error.MissingPeerCertificate;
    return tls_identity.verifiedPeerIdFromQuicLeafCertificate(
        std.heap.page_allocator,
        der,
        expected,
        @import("wt-platform").realtimeSeconds(),
    ) catch |err| switch (err) {
        error.PeerIdMismatch => error.PeerIdMismatch,
        else => error.InvalidPeerCertificate,
    };
}

/// A fresh native QUIC endpoint that joins the listener's local UDP port for
/// simultaneous DCUtR dialing. Pass `Identity.clientTlsConfig()` so the
/// remote peer's WT identity certificate and TLS CertificateVerify are checked.
pub fn directClientConfig(
    comptime ClientConfig: type,
    address: []const u8,
    port: u16,
    local_port: u16,
    server_name: []const u8,
    tls_config: anytype,
) ClientConfig {
    return .{
        .address = address,
        .port = port,
        .local_port = local_port,
        .reuse_port = true,
        .server_name = server_name,
        .alpn = alpn,
        .tls_config = tls_config,
        .skip_cert_verify = false,
    };
}

pub const Role = enum { initiator, responder };

pub const FeedResult = struct {
    /// Bytes the event-loop handler should write back on the same QUIC stream.
    response: []const u8,
    /// True once a protocol has been accepted. `protocol` then names it.
    complete: bool,
    protocol: ?[]const u8,
    /// Application bytes coalesced after the last negotiation token.
    tail: []const u8,
};

/// Incremental WT protocol negotiation handshake state for one raw QUIC
/// bidirectional stream. The first application bytes can share a QUIC frame
/// with the final negotiation token and are returned in `FeedResult.tail`.
pub const Negotiator = struct {
    role: Role,
    protocol_id: []const u8,
    supported: []const []const u8 = &.{},
    input: [max_handshake_bytes]u8 = undefined,
    input_len: usize = 0,
    output: [max_handshake_bytes]u8 = undefined,
    output_len: usize = 0,
    phase: enum { peer_header, peer_protocol, complete, rejected } = .peer_header,
    selected_protocol: ?[]const u8 = null,

    pub fn initInitiator(protocol_id: []const u8) Error!Negotiator {
        try validateProtocolId(protocol_id);
        var result: Negotiator = .{ .role = .initiator, .protocol_id = protocol_id };
        result.appendOutput(negotiation_header) catch unreachable;
        result.appendOutput(protocol_id) catch unreachable;
        result.appendOutput("\n") catch unreachable;
        return result;
    }

    pub fn initResponder(supported: []const []const u8) Error!Negotiator {
        if (supported.len == 0) return error.UnsupportedProtocol;
        for (supported) |id| try validateProtocolId(id);
        return .{ .role = .responder, .protocol_id = "", .supported = supported };
    }

    pub fn takeInitialOutput(self: *Negotiator) []const u8 {
        const out = self.output[0..self.output_len];
        self.output_len = 0;
        return out;
    }

    pub fn feed(self: *Negotiator, data: []const u8) Error!FeedResult {
        if (self.phase == .complete) return .{
            .response = &.{},
            .complete = true,
            .protocol = if (self.role == .initiator) self.protocol_id else null,
            .tail = data,
        };
        if (self.phase == .rejected) return error.UnsupportedProtocol;
        if (data.len > self.input.len - self.input_len) return error.ProtocolNegotiationTooLarge;
        @memcpy(self.input[self.input_len..][0..data.len], data);
        self.input_len += data.len;

        var consumed: usize = 0;
        while (std.mem.indexOfScalarPos(u8, self.input[0..self.input_len], consumed, '\n')) |newline| {
            const line = self.input[consumed..newline];
            consumed = newline + 1;
            switch (self.phase) {
                .peer_header => {
                    if (!std.mem.eql(u8, line, "/wt/p2p/1")) return error.MalformedNegotiation;
                    if (self.role == .responder) try self.appendOutput(negotiation_header);
                    self.phase = .peer_protocol;
                },
                .peer_protocol => switch (self.role) {
                    .initiator => {
                        if (std.mem.eql(u8, line, "na")) return error.UnsupportedProtocol;
                        if (!std.mem.eql(u8, line, self.protocol_id)) return error.MalformedNegotiation;
                        self.phase = .complete;
                        break;
                    },
                    .responder => {
                        if (self.findSupported(line)) |accepted| {
                            try self.appendOutput(accepted);
                            try self.appendOutput("\n");
                            self.selected_protocol = accepted;
                            self.phase = .complete;
                            break;
                        }
                        try self.appendOutput("na\n");
                    },
                },
                .complete => break,
                .rejected => return error.UnsupportedProtocol,
            }
        }

        const tail_len = self.input_len - consumed;
        if (self.phase == .complete) {
            const tail = self.input[consumed..][0..tail_len];
            self.input_len = 0;
            return .{
                .response = self.takeOutput(),
                .complete = true,
                .protocol = if (self.role == .initiator) self.protocol_id else self.findSupportedProtocol(),
                .tail = tail,
            };
        }
        if (consumed > 0) {
            std.mem.copyForwards(u8, self.input[0..tail_len], self.input[consumed..][0..tail_len]);
            self.input_len = tail_len;
        }
        return .{
            .response = self.takeOutput(),
            .complete = false,
            .protocol = null,
            .tail = &.{},
        };
    }

    fn takeOutput(self: *Negotiator) []const u8 {
        const out = self.output[0..self.output_len];
        self.output_len = 0;
        return out;
    }

    fn appendOutput(self: *Negotiator, bytes: []const u8) Error!void {
        if (bytes.len > self.output.len - self.output_len) return error.ProtocolNegotiationTooLarge;
        @memcpy(self.output[self.output_len..][0..bytes.len], bytes);
        self.output_len += bytes.len;
    }

    fn findSupported(self: *const Negotiator, id: []const u8) ?[]const u8 {
        for (self.supported) |supported| if (std.mem.eql(u8, id, supported)) return supported;
        return null;
    }

    fn findSupportedProtocol(self: *const Negotiator) ?[]const u8 {
        // The responder selects the requested protocol after validating it.
        return if (self.phase == .complete) self.selected_protocol else null;
    }
};

/// Open a new raw QUIC stream and send the first WT protocol negotiation message.
/// Both WT server Session and ClientSession implement this small surface.
pub fn openProtocol(session: anytype, protocol_id: []const u8) Error!struct { stream_id: u64, negotiator: Negotiator } {
    if (!std.mem.eql(u8, session.alpn(), alpn)) return error.NotWtP2pQuic;
    var negotiator = try Negotiator.initInitiator(protocol_id);
    const stream_id = try session.openStream();
    try session.writeStream(stream_id, negotiator.takeInitialOutput());
    return .{ .stream_id = stream_id, .negotiator = negotiator };
}

/// Feed received stream bytes through negotiation and write any WT negotiation
/// response on the same WT QUIC session.
pub fn negotiateData(session: anytype, stream_id: u64, state: *Negotiator, data: []const u8) Error!FeedResult {
    const result = try state.feed(data);
    if (result.response.len > 0) try session.writeStream(stream_id, result.response);
    return result;
}

fn validateProtocolId(id: []const u8) Error!void {
    if (id.len < 2 or id.len > max_protocol_id_bytes or id[0] != '/') return error.InvalidProtocolId;
    for (id) |c| if (c == '\n' or c == '\r' or c == 0) return error.InvalidProtocolId;
}

test "WT protocol negotiation negotiates on QUIC stream and preserves coalesced payload" {
    var initiator = try Negotiator.initInitiator("/wt/p2p/autonat/1");
    try std.testing.expectEqualStrings(
        "/wt/p2p/1\n/wt/p2p/autonat/1\n",
        initiator.takeInitialOutput(),
    );
    var responder = try Negotiator.initResponder(&.{"/wt/p2p/autonat/1"});
    const response = try responder.feed("/wt/p2p/1\n/wt/p2p/autonat/1\nrequest");
    try std.testing.expect(response.complete);
    try std.testing.expectEqualStrings("/wt/p2p/1\n/wt/p2p/autonat/1\n", response.response);
    try std.testing.expectEqualStrings("request", response.tail);

    const accepted = try initiator.feed(response.response);
    try std.testing.expect(accepted.complete);
    try std.testing.expectEqualStrings("/wt/p2p/autonat/1", accepted.protocol.?);
}

test "direct dial config joins the listener UDP port for DCUtR" {
    const TestClientConfig = struct {
        address: []const u8,
        port: u16,
        local_port: u16,
        reuse_port: bool,
        server_name: []const u8,
        alpn: ?[]const u8,
        tls_config: u8,
        skip_cert_verify: bool,
    };
    const config = directClientConfig(TestClientConfig, "127.0.0.1", 4433, 4433, "peer.example", 1);
    try std.testing.expectEqual(@as(u16, 4433), config.local_port);
    try std.testing.expect(config.reuse_port);
    try std.testing.expect(!config.skip_cert_verify);
    try std.testing.expectEqualStrings(alpn, config.alpn.?);
}

test "openProtocol sends negotiation over a raw QUIC client stream" {
    const FakeSession = struct {
        next_id: u64 = 0,
        wrote: []const u8 = &.{},

        fn alpn(_: *const @This()) []const u8 {
            return tls_identity.quic_application_layer_protocol;
        }
        fn openStream(self: *@This()) !u64 {
            self.next_id = 4;
            return self.next_id;
        }
        fn writeStream(self: *@This(), _: u64, data: []const u8) !void {
            self.wrote = data;
        }
    };
    var session: FakeSession = .{};
    const opened = try openProtocol(&session, "/wt/p2p/identify/1");
    try std.testing.expectEqual(@as(u64, 4), opened.stream_id);
    try std.testing.expectEqualStrings(
        "/wt/p2p/1\n/wt/p2p/identify/1\n",
        session.wrote,
    );
}

test "WT WT negotiation rejects unsupported protocol IDs" {
    var responder = try Negotiator.initResponder(&.{"/wt/p2p/identify/1"});
    const response = try responder.feed("/wt/p2p/1\n/wt/p2p/autonat/1\n");
    try std.testing.expect(!response.complete);
    try std.testing.expectEqualStrings("/wt/p2p/1\nna\n", response.response);
}
