const std = @import("std");
const quic = @import("root.zig");

const kib: usize = 1024;
const mib: usize = 1024 * kib;

pub const default_deadline_ms: u32 = 5 * std.time.ms_per_s;
pub const default_max_envelope_bytes: usize = 64 * kib;
pub const default_max_payload_bytes: usize = 16 * mib;

pub const Request = struct {
    target: []const u8 = "services",
    service: []const u8,
    method: []const u8,
    scope: []const u8 = "",
    user: []const u8 = "",
    auth: []const u8 = "",
    body: []const u8,
    codec: quic.envelope.PayloadCodec = .json,
    deadline_ms: u32 = default_deadline_ms,
};

pub const Config = struct {
    address: []const u8,
    port: u16,
    server_name: []const u8,
    ca_file: []const u8,
    alpn: []const u8 = "solenopsys-rpc/1",
    identity: []const u8,
    packet_size: u16 = 1200,
    timeout_ms: u32 = default_deadline_ms,
    max_envelope_bytes: usize = default_max_envelope_bytes,
    max_payload_bytes: usize = default_max_payload_bytes,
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

/// Sends one NRPC request directly to a QUIC endpoint and waits for its response.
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
        .codec = request.codec,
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
        .conn_config = .{ .disable_pmtud = true, .initial_max_packet_size = config.packet_size, .max_idle_timeout = @intCast(config.timeout_ms) },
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

const BatchHandler = struct {
    allocator: std.mem.Allocator,
    frames: []const []const u8,
    raw_responses: []std.ArrayList(u8),
    index: usize = 0,
    failed: bool = false,

    pub const protocol: quic.wt_event_loop.Protocol = .quic;

    fn sendCurrent(self: *@This(), session: *quic.ClientSession) void {
        if (self.index >= self.frames.len) {
            session.closeConnection();
            return;
        }
        const stream = session.openStream() catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.writeStream(stream, self.frames[self.index]) catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.closeQuicStream(stream);
    }

    pub fn onConnected(self: *@This(), session: *quic.ClientSession) void {
        self.sendCurrent(session);
    }

    pub fn onStreamData(self: *@This(), session: *quic.ClientSession, _: u64, data: []const u8, fin: bool) void {
        if (self.index >= self.raw_responses.len) return;
        self.raw_responses[self.index].appendSlice(self.allocator, data) catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        if (fin) {
            self.index += 1;
            self.sendCurrent(session);
        }
    }
};

/// Sends a batch of NRPC requests sequentially over ONE persistent QUIC connection
/// (1 TLS 1.3 handshake for the entire batch).
pub fn callBatch(allocator: std.mem.Allocator, config: Config, requests: []const Request) ![]Response {
    if (requests.len == 0) return allocator.alloc(Response, 0);

    const request_ids = try allocator.alloc([]u8, requests.len);
    var built_ids: usize = 0;
    defer {
        for (request_ids[0..built_ids]) |id| allocator.free(id);
        allocator.free(request_ids);
    }

    const frames = try allocator.alloc([]u8, requests.len);
    var built_frames: usize = 0;
    defer {
        for (frames[0..built_frames]) |f| allocator.free(f);
        allocator.free(frames);
    }

    for (requests, 0..) |req, i| {
        const rid = try std.fmt.allocPrint(allocator, "{s}:nrpc:{x}", .{ config.identity, request_sequence.fetchAdd(1, .monotonic) });
        request_ids[i] = rid;
        built_ids += 1;

        const env = quic.Envelope{
            .kind = .request,
            .request_id = rid,
            .to = .{ .target = req.target, .service = req.service },
            .from = .{ .target = config.identity, .service = req.service },
            .method = req.method,
            .scope = req.scope,
            .user = req.user,
            .auth = req.auth,
            .codec = req.codec,
            .deadline_ms = req.deadline_ms,
        };
        const env_bytes = try quic.envelope.encodeAlloc(allocator, &env);
        defer allocator.free(env_bytes);
        frames[i] = try quic.Frame.encodeAlloc(allocator, .{ .envelope = env_bytes, .payload = req.body }, .{
            .max_envelope_bytes = config.max_envelope_bytes,
            .max_payload_bytes = config.max_payload_bytes,
        });
        built_frames += 1;
    }

    const raw_responses = try allocator.alloc(std.ArrayList(u8), requests.len);
    @memset(raw_responses, .empty);
    defer {
        for (raw_responses) |*r| r.deinit(allocator);
        allocator.free(raw_responses);
    }

    var handler: BatchHandler = .{
        .allocator = allocator,
        .frames = frames,
        .raw_responses = raw_responses,
    };
    const Peer = quic.Peer(BatchHandler);
    var peer = try Peer.init(allocator, &handler, .{
        .address = config.address,
        .port = config.port,
        .server_name = config.server_name,
        .alpn = config.alpn,
        .ca = .{ .file = config.ca_file },
        .conn_config = .{ .disable_pmtud = true, .initial_max_packet_size = config.packet_size, .max_idle_timeout = @intCast(config.timeout_ms) },
    });
    defer peer.deinit();
    try peer.run();
    if (handler.failed or handler.index != requests.len) return error.QuicRequestFailed;

    const responses = try allocator.alloc(Response, requests.len);
    var decoded_count: usize = 0;
    errdefer {
        for (responses[0..decoded_count]) |*r| r.deinit(allocator);
        allocator.free(responses);
    }

    for (raw_responses, 0..) |raw, i| {
        const decoded = (try quic.Frame.decode(raw.items, .{
            .max_envelope_bytes = config.max_envelope_bytes,
            .max_payload_bytes = config.max_payload_bytes,
        })) orelse return error.IncompleteResponse;
        if (decoded.consumed != raw.items.len) return error.TrailingResponseData;
        const resp_env = try quic.envelope.decode(decoded.message.envelope);
        if (!std.mem.eql(u8, resp_env.request_id, request_ids[i])) return error.ResponseIdMismatch;
        if (resp_env.kind != .response and resp_env.kind != .@"error") return error.InvalidResponseKind;
        responses[i] = .{
            .body = try allocator.dupe(u8, decoded.message.payload),
            .kind = resp_env.kind,
            .error_code = try allocator.dupe(u8, resp_env.error_code),
        };
        decoded_count += 1;
    }
    return responses;
}
