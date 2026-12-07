comptime {
    _ = @import("wt-test-platform");
}

const std = @import("std");
const rt = @import("rutineset");
const quic = @import("quic-routine");

const Udp = struct {
    response: ?rt.Message = null,
    returned: ?[]u8 = null,

    fn receive(context: rt.Context, message: rt.Message) rt.Error!void {
        const self = context.data(Udp);
        self.response = message;
        self.returned = context.block(message);
    }

    fn transfer(self: *Udp, runtime: *rt.Runtime, udp: *const rt.Routine, target: rt.Endpoint, kind: quic.Kind, len: usize, request_id: u32) !usize {
        self.response = null;
        self.returned = null;
        const context: rt.Context = .{ .runtime = runtime, .routine = udp };
        try context.send(.{
            .target = target,
            .kind = @backingInt(kind),
            .request_id = request_id,
            .block_id = 1,
            .length = @intCast(len),
        });
        try runtime.tick();
        try std.testing.expect(self.response == null);
        try runtime.tick();

        const response = self.response orelse return error.MissingResponse;
        const expected: quic.Kind = if (kind == .transmit_buffer) .transmit_ready else .received;
        try std.testing.expectEqual(@backingInt(expected), response.kind);
        try std.testing.expectEqual(request_id, response.request_id);
        try std.testing.expectEqual(@as(u32, 0), response.status);
        const returned = self.returned orelse return error.MissingSharedBlock;
        try std.testing.expectEqual(@as(usize, response.length), returned.len);
        return returned.len;
    }
};

test "QUIC handshake and stream over command rings with a shared UDP buffer" {
    const allocator = std.testing.allocator;
    const client = try allocator.create(quic.Connection);
    defer allocator.destroy(client);
    const alpn = [_][]const u8{"detonation"};
    try quic.connectInto(client, allocator, "localhost", .{}, .{
        .cert_chain_der = &.{},
        .private_key_bytes = &.{},
        .alpn = &alpn,
        .server_name = "localhost",
        .skip_cert_verify = true, // The in-process fixture supplies a raw P-256 key.
    }, null);
    defer client.deinit();

    const Ecdsa = std.crypto.sign.ecdsa.EcdsaP256Sha256;
    const keys = Ecdsa.KeyPair.generate(std.testing.io);
    const private_key = keys.secret_key.toBytes();
    const public_key = keys.public_key.toUncompressedSec1();
    const certificates = [_][]const u8{&public_key};
    var server = quic.ConnectionManager.init(allocator, .{
        .cert_chain_der = &certificates,
        .private_key_bytes = &private_key,
        .alpn = &alpn,
    }, .{}, @splat(1), @splat(2));
    defer server.deinit();
    server.max_connections = 1;

    const client_address = quic.address.ipv4(.{ 10, 0, 0, 1 }, 40000);
    const server_address = quic.address.ipv4(.{ 10, 0, 0, 2 }, 4433);
    client.paths[0].local_addr = client_address;
    client.paths[0].peer_addr = server_address;
    var client_state: quic.State = .{ .role = .{ .client = client }, .local = client_address, .remote = server_address, .udp = 1, .timer = 1 };
    var server_state: quic.State = .{ .role = .{ .server = &server }, .local = server_address, .remote = client_address, .udp = 1, .timer = 1 };
    var udp: Udp = .{};
    const routines = [_]rt.Routine{
        .{ .endpoint = 1, .handle = Udp.receive, .user_data = &udp },
        client_state.descriptor(2),
        server_state.descriptor(3),
    };
    const sets = [_]rt.RutineSet{.{ .id = 1, .routines = &routines, .autostart = true }};
    var runtime: rt.Runtime = .{};
    try runtime.init(&sets, .trusted, &udp);
    const context: rt.Context = .{ .runtime = &runtime, .routine = &routines[0] };
    var bytes: [1500]u8 = undefined;
    try context.registerBlock(1, &bytes);

    const payload = "detonation";
    var stream_id: ?u64 = null;
    for (0..128) |attempt| {
        if (client.isEstablished() and stream_id == null) {
            const stream = try client.openStream();
            try stream.send.writeData(payload);
            stream.send.close();
            stream_id = stream.stream_id;
        }

        const length = try udp.transfer(&runtime, &routines[0], 2, .transmit_buffer, bytes.len, 1);
        if (attempt == 0) {
            try std.testing.expect(length >= 1200);
            try std.testing.expectEqual(@as(u8, 0xc0), bytes[0] & 0xc0);
        }
        if (length != 0) {
            try std.testing.expectEqual(@intFromPtr(&bytes), @intFromPtr(udp.returned.?.ptr));
            _ = try udp.transfer(&runtime, &routines[0], 3, .receive, length, 2);
        }
        const reply_length = try udp.transfer(&runtime, &routines[0], 3, .transmit_buffer, bytes.len, 3);
        if (reply_length != 0) _ = try udp.transfer(&runtime, &routines[0], 2, .receive, reply_length, 4);

        if (stream_id) |id| {
            if (server.entries.items.len == 0) continue;
            const connection = server.entries.items[0].conn;
            const stream = connection.streams.getStream(id) orelse continue;
            if (stream.recv.read()) |received| {
                defer allocator.free(received);
                try std.testing.expectEqualStrings(payload, received);
                return;
            }
        }
    }
    return error.HandshakeOrStreamTimeout;
}
