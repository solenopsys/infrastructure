//! Protocol-level integration tests ported from original project's membuf examples.
//! These exercise protocol engines together; they do not exercise WT networking.

const std = @import("std");
const Io = std.Io;
const p2p = @import("root.zig");
const wall_time = @import("primitives/wall_time.zig");

test "AutoNAT v1 client/server round trip updates reachability" {
    const allocator = std.testing.allocator;
    const DialStub = struct {
        fn dial(_: ?*anyopaque, addr: []const u8, _: u64) p2p.autonat.DialBackResult {
            return if (std.mem.indexOf(u8, addr, "203.0.113") != null) .ok else .dial_error;
        }
    };

    var server = p2p.autonat.Server.init(allocator, .{}, DialStub.dial);
    var client = p2p.autonat.Client.init(allocator, .{
        .policy = .{ .confidence_threshold = 1, .failure_threshold = 99 },
    });
    defer client.deinit();

    const local_peer = try p2p.PeerId.random();
    const addrs = [_][]const u8{"/ip4/203.0.113.5/udp/4001/quic-v1"};
    const probe = (try client.poll(0, local_peer, &addrs, false)).?;
    defer client.freeProbeMessage(probe.wire_message);

    var request_buf: [4096]u8 = undefined;
    var response_buf: [4096]u8 = undefined;
    var request_writer = Io.Writer.fixed(&request_buf);
    try p2p.autonat.wire.writeLengthPrefixed(&request_writer, probe.wire_message);

    var request_reader = Io.Reader.fixed(request_buf[0..request_writer.end]);
    var response_writer = Io.Writer.fixed(&response_buf);
    try server.handleV1Stream(&request_reader, &response_writer, .{ .v4 = .{ 203, 0, 113, 5 } }, false);

    var response_reader = Io.Reader.fixed(response_buf[0..response_writer.end]);
    const response_frame = try p2p.autonat.wire.readLengthPrefixedAlloc(
        &response_reader,
        allocator,
        p2p.autonat.wire.Limits.standard.max_frame_bytes,
    );
    defer allocator.free(response_frame);
    const response = try p2p.autonat.wire.decodeV1Owned(allocator, response_frame, .standard);
    defer p2p.autonat.wire.freeV1Owned(allocator, response);
    switch (response) {
        .dial_response => |dial_response| try client.handleV1DialResponse(dial_response, &addrs),
        else => return error.UnexpectedResponse,
    }

    try std.testing.expectEqual(p2p.autonat.NatStatus.public, client.natStatus());
}

test "Circuit Relay v2 reservation request round trips through server" {
    const allocator = std.testing.allocator;
    const relay_peer = try p2p.PeerId.random();
    const client_peer = try p2p.PeerId.random();
    var server = p2p.relay.Server.init(allocator, .{
        .relay_addrs = &.{"/ip4/203.0.113.1/udp/4001/quic-v1"},
    }, relay_peer);
    defer server.deinit();
    var client = p2p.relay.Client.init(allocator, .{});
    defer client.deinit();

    var request_buf: [4096]u8 = undefined;
    var response_buf: [4096]u8 = undefined;
    var request_writer = Io.Writer.fixed(&request_buf);
    const request = try client.buildReserveRequest();
    defer allocator.free(request);
    try p2p.relay.wire.writeLengthPrefixed(&request_writer, request);

    var request_reader = Io.Reader.fixed(request_buf[0..request_writer.end]);
    var response_writer = Io.Writer.fixed(&response_buf);
    try server.handleHopStream(&request_reader, &response_writer, client_peer, false);

    var response_reader = Io.Reader.fixed(response_buf[0..response_writer.end]);
    const response_frame = try p2p.relay.wire.readLengthPrefixedAlloc(
        &response_reader,
        allocator,
        p2p.relay.wire.Limits.standard.max_frame_bytes,
    );
    defer allocator.free(response_frame);
    try client.parseReserveResponse(response_frame, relay_peer);
    try std.testing.expect(client.reservation != null);
}

test "DCUtR CONNECT reply schedules a direct dial" {
    const allocator = std.testing.allocator;
    const addrs = [_][]const u8{"/ip4/1.2.3.4/udp/4001/quic-v1"};
    var coordinator = p2p.dcutr.Coordinator.init(allocator, .{}, .initiator);
    defer coordinator.deinit();
    coordinator.connect_sent_ms = wall_time.milliTimestamp();

    const reply = try p2p.dcutr.wire.encode(allocator, .{ .msg_type = .connect, .obs_addrs = &addrs });
    defer allocator.free(reply);
    const sync = try coordinator.onRemoteConnectReply(reply);
    defer allocator.free(sync);

    var dial = coordinator.pollDial(wall_time.milliTimestamp() + 1000) orelse
        return error.ExpectedDirectDial;
    defer dial.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 1), dial.addrs.len);
    try std.testing.expectEqualStrings(addrs[0], dial.addrs[0]);
}

test "Gossipsub handles GRAFT after local subscription" {
    const allocator = std.testing.allocator;
    const local_peer = try p2p.PeerId.random();
    const remote_peer = try p2p.PeerId.random();
    var gossip = try p2p.Gossipsub.init(allocator, .{ .local_peer_id = local_peer });
    defer gossip.deinit();

    try gossip.subscribe("blocks");
    const subscribe = gossip.popOutboxDelivery() orelse return error.ExpectedSubscribe;
    defer allocator.free(subscribe.wire);
    try std.testing.expect(subscribe.to == null);

    gossip.onPeerConnected(remote_peer);
    const graft = try p2p.gossipsub.control.encodeGraft(allocator, "blocks");
    defer allocator.free(graft);
    const rpc = try p2p.gossipsub.rpc.encodeControlOnlyRpc(allocator, graft);
    defer allocator.free(rpc);
    try gossip.handleInboundRpc(remote_peer, rpc);

    try std.testing.expectEqual(@as(?usize, 1), gossip.meshPeerCountForTopic("blocks"));
}

test "Identify payload round trips protocol metadata" {
    const allocator = std.testing.allocator;
    const addresses = [_][]const u8{"/ip4/127.0.0.1/udp/4001/quic-v1"};
    const protocols = [_][]const u8{p2p.autonat.v1_protocol_id};
    const payload = try p2p.identify.encode(allocator, .{
        .protocol_version = "wt/1",
        .agent_version = "wt-p2p-test",
        .listen_addrs = &addresses,
        .protocols = &protocols,
    });
    defer allocator.free(payload);

    var decoded = try p2p.identify.decodeOwned(allocator, payload, .standard);
    defer decoded.deinit(allocator);
    try std.testing.expectEqualStrings("wt/1", decoded.protocol_version.?);
    try std.testing.expectEqualStrings("wt-p2p-test", decoded.agent_version.?);
    try std.testing.expectEqualStrings(addresses[0], decoded.listen_addrs[0]);
    try std.testing.expectEqualStrings(protocols[0], decoded.protocols[0]);
}

test "Peer ID byte encoding round trips" {
    const peer_id = try p2p.PeerId.random();
    var bytes: [128]u8 = undefined;
    const encoded = try peer_id.toBytes(&bytes);
    const decoded = try p2p.PeerId.fromBytes(encoded);
    try std.testing.expect(peer_id.eql(&decoded));
}

test "WT QUIC adapter creates mutually authenticated WT TLS identity" {
    const allocator = std.testing.allocator;
    const seed: [32]u8 = @splat(0x24);
    const host_key = p2p.keypair.KeyPair{
        .ed25519 = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(seed),
    };
    var identity = try p2p.transport.quic.Identity.init(allocator, host_key);
    defer identity.deinit();

    const authenticated = try identity.verifyPeerId(identity.generated.cert_der);
    try std.testing.expect(identity.peer_id.eql(&authenticated));
    const client_tls = identity.clientTlsConfig();
    const server_tls = identity.serverTlsConfig();
    try std.testing.expectEqualStrings("wtp2p", client_tls.alpn[0]);
    try std.testing.expectEqualStrings("wtp2p", server_tls.alpn[0]);
    try std.testing.expect(client_tls.peer_certificate_verifier != null);
    try std.testing.expect(server_tls.client_auth.?.peer_certificate_verifier != null);
}
