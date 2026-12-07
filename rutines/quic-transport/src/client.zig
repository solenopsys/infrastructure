const std = @import("std");
const quic = @import("root.zig");

pub const Request = struct {
    target: []const u8 = "services",
    service: []const u8,
    method: []const u8,
    scope: []const u8 = "",
    user: []const u8 = "",
    auth: []const u8 = "",
    body: []const u8,
    deadline_ms: u32 = 5_000,
};

pub const Config = struct {
    address: []const u8,
    port: u16,
    server_name: []const u8,
    ca_file: []const u8,
    alpn: []const u8 = "solenopsys-rpc/1",
    identity: []const u8,
    timeout_ms: u32 = 5_000,
    max_envelope_bytes: usize = 64 * 1024,
    max_payload_bytes: usize = 16 * 1024 * 1024,
};

pub const Response = struct {
    body: []u8,
    kind: quic.envelope.Kind,
    error_code: []u8,

    pub fn ok(self: Response) bool {
        return self.kind == .response;
    }

    pub fn deinit(self: *Response, allocator: std.mem.Allocator) void {
        allocator.free(self.body);
        allocator.free(self.error_code);
        self.* = undefined;
    }
};

const Handler = struct {
    allocator: std.mem.Allocator,
    frame: []const u8,
    response: std.ArrayList(u8) = .empty,
    failed: bool = false,

    pub const protocol: quic.wt_event_loop.Protocol = .quic;

    pub fn onConnected(self: *@This(), session: *quic.ClientSession) void {
        const stream = session.openStream() catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.writeStream(stream, self.frame) catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.closeQuicStream(stream);
    }

    pub fn onStreamData(self: *@This(), session: *quic.ClientSession, _: u64, data: []const u8, fin: bool) void {
        self.response.appendSlice(self.allocator, data) catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        if (fin) session.closeConnection();
    }
};

var request_sequence: std.atomic.Value(u64) = .init(0);

/// Sends one JSON NRPC request directly to a QUIC endpoint and waits for its response.
pub fn call(allocator: std.mem.Allocator, config: Config, request: Request) !Response {
    const request_id = try std.fmt.allocPrint(allocator, "{s}:nrpc:{x}", .{ config.identity, request_sequence.fetchAdd(1, .monotonic) });
    defer allocator.free(request_id);
    const envelope = quic.Envelope{
        .kind = .request,
        .request_id = request_id,
        .to = .{ .target = request.target, .service = request.service },
        .from = .{ .target = config.identity, .service = request.service },
        .method = request.method,
        .scope = request.scope,
        .user = request.user,
        .auth = request.auth,
        .codec = .json,
        .deadline_ms = request.deadline_ms,
    };
    const envelope_bytes = try quic.envelope.encodeAlloc(allocator, &envelope);
    defer allocator.free(envelope_bytes);
    const frame = try quic.Frame.encodeAlloc(allocator, .{ .envelope = envelope_bytes, .payload = request.body }, .{
        .max_envelope_bytes = config.max_envelope_bytes,
        .max_payload_bytes = config.max_payload_bytes,
    });
    defer allocator.free(frame);

    var handler: Handler = .{ .allocator = allocator, .frame = frame };
    defer handler.response.deinit(allocator);
    const Peer = quic.Peer(Handler);
    var peer = try Peer.init(allocator, &handler, .{
        .address = config.address,
        .port = config.port,
        .server_name = config.server_name,
        .alpn = config.alpn,
        .ca = .{ .file = config.ca_file },
        .conn_config = .{ .max_idle_timeout = @intCast(config.timeout_ms) },
    });
    defer peer.deinit();
    try peer.run();
    if (handler.failed) return error.QuicRequestFailed;

    const decoded = (try quic.Frame.decode(handler.response.items, .{
        .max_envelope_bytes = config.max_envelope_bytes,
        .max_payload_bytes = config.max_payload_bytes,
    })) orelse return error.IncompleteResponse;
    if (decoded.consumed != handler.response.items.len) return error.TrailingResponseData;
    const response_envelope = try quic.envelope.decode(decoded.message.envelope);
    if (!std.mem.eql(u8, response_envelope.request_id, request_id)) return error.ResponseIdMismatch;
    if (response_envelope.kind != .response and response_envelope.kind != .@"error") return error.InvalidResponseKind;
    return .{
        .body = try allocator.dupe(u8, decoded.message.payload),
        .kind = response_envelope.kind,
        .error_code = try allocator.dupe(u8, response_envelope.error_code),
    };
}
