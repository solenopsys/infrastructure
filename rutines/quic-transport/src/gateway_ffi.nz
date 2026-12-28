//! Native Zig ReleaseFast C-ABI shared library (`libdetonation_gateway.so`)
//! for high-speed Python/host gateways talking to Detonation over QUIC/NRPC.
//! Eliminates subprocess spawning, repeated QUIC handshakes, and pure-Python LZ4.
const std = @import("std");
const quic = @import("quic-transport");
pub const std_options: std.Options = .{ .log_level = .warn };

const kib: usize = 1024;
const mib: usize = 1024 * kib;
const max_frame_envelope: usize = 64 * kib;
const max_frame_payload: usize = 2 * mib;

pub fn lz4DecompressBlock(src: []const u8, dst: []u8) !usize {
    var s: usize = 0;
    var d: usize = 0;
    while (s < src.len) {
        const token = src[s];
        s += 1;
        var lit_len: usize = token >> 4;
        if (lit_len == 15) {
            while (s < src.len) {
                const extra = src[s];
                s += 1;
                lit_len += extra;
                if (extra != 255) break;
            }
        }
        if (s + lit_len > src.len or d + lit_len > dst.len) return error.CorruptLz4;
        @memcpy(dst[d..][0..lit_len], src[s..][0..lit_len]);
        s += lit_len;
        d += lit_len;
        if (s == src.len) break;
        if (s + 2 > src.len) return error.CorruptLz4;
        const offset: usize = @as(usize, src[s]) | (@as(usize, src[s + 1]) << 8);
        s += 2;
        if (offset == 0 or offset > d) return error.CorruptLz4;
        var match_len: usize = (token & 0x0f) + 4;
        if ((token & 0x0f) == 15) {
            while (s < src.len) {
                const extra = src[s];
                s += 1;
                match_len += extra;
                if (extra != 255) break;
            }
        }
        if (d + match_len > dst.len) return error.CorruptLz4;
        var m_src = d - offset;
        for (0..match_len) |_| {
            dst[d] = dst[m_src];
            d += 1;
            m_src += 1;
        }
    }
    return d;
}

fn encodeNrpcFrame(
    allocator: std.mem.Allocator,
    rid: []const u8,
    auth: []const u8,
    service: []const u8,
    method: []const u8,
    payload: []const u8,
) ![]u8 {
    const env = quic.Envelope{
        .kind = .request,
        .request_id = rid,
        .to = .{ .target = "services", .service = service },
        .from = .{ .target = "gateway-ffi", .service = service },
        .method = method,
        .auth = auth,
        .codec = .json,
        .deadline_ms = 15_000,
    };
    const env_bytes = try quic.envelope.encodeAlloc(allocator, &env);
    defer allocator.free(env_bytes);
    return quic.Frame.encodeAlloc(allocator, .{ .envelope = env_bytes, .payload = payload }, .{
        .max_envelope_bytes = max_frame_envelope,
        .max_payload_bytes = max_frame_payload,
    });
}

fn decodeReplyPayload(allocator: std.mem.Allocator, raw_frame: []const u8) ![]u8 {
    const decoded = (try quic.Frame.decode(raw_frame, .{
        .max_envelope_bytes = max_frame_envelope,
        .max_payload_bytes = max_frame_payload,
    })) orelse return error.IncompleteFrame;
    const env = try quic.envelope.decode(decoded.message.envelope);
    if (env.kind != .response) return error.NrpcError;
    return allocator.dupe(u8, decoded.message.payload);
}

const SingleCallHandler = struct {
    allocator: std.mem.Allocator,
    req_frame: []const u8,
    rx: std.ArrayListUnmanaged(u8) = .empty,
    done: bool = false,
    failed: bool = false,

    pub const protocol: quic.wt_event_loop.Protocol = .quic;

    pub fn onConnected(self: *@This(), session: *quic.ClientSession) void {
        const stream = session.openStream() catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.writeStream(stream, self.req_frame) catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.closeQuicStream(stream);
    }

    pub fn onStreamData(self: *@This(), session: *quic.ClientSession, _: u64, data: []const u8, fin: bool) void {
        if (data.len > 0) {
            self.rx.appendSlice(self.allocator, data) catch {
                self.failed = true;
                session.closeConnection();
                return;
            };
        }
        if (fin) {
            self.done = true;
            session.closeConnection();
        }
    }
};

fn runPeer(comptime Handler: type, allocator: std.mem.Allocator, handler: *Handler, address: []const u8, port: u16, ca_file: []const u8) !void {
    const Peer = quic.Peer(Handler);
    var peer = try Peer.init(allocator, handler, .{
        .address = address,
        .port = port,
        .server_name = "localhost",
        .alpn = "solenopsys-rpc/1",
        .ca = .{ .file = ca_file },
        .conn_config = .{
            .disable_pmtud = true,
            .max_idle_timeout = 15_000,
            .initial_max_data = 16 * mib,
            .initial_max_stream_data_bidi_local = 8 * mib,
            .initial_max_stream_data_bidi_remote = 8 * mib,
        },
    });
    defer peer.deinit();
    try peer.run();
}

export fn detonation_lz4_decompress(
    src_ptr: [*]const u8,
    src_len: usize,
    dst_ptr: [*]u8,
    dst_cap: usize,
) isize {
    const out_len = lz4DecompressBlock(src_ptr[0..src_len], dst_ptr[0..dst_cap]) catch return -1;
    return @intCast(out_len);
}

export fn detonation_nrpc_call(
    addr_ptr: [*]const u8,
    addr_len: usize,
    port: u16,
    ca_ptr: [*]const u8,
    ca_len: usize,
    auth_ptr: [*]const u8,
    auth_len: usize,
    service_ptr: [*]const u8,
    service_len: usize,
    method_ptr: [*]const u8,
    method_len: usize,
    payload_ptr: [*]const u8,
    payload_len: usize,
    out_ptr: [*]u8,
    out_cap: usize,
) isize {
    const allocator = std.heap.smp_allocator;
    const req_frame = encodeNrpcFrame(
        allocator,
        "gw-1",
        auth_ptr[0..auth_len],
        service_ptr[0..service_len],
        method_ptr[0..method_len],
        payload_ptr[0..payload_len],
    ) catch return -2;
    defer allocator.free(req_frame);

    var handler: SingleCallHandler = .{ .allocator = allocator, .req_frame = req_frame };
    defer handler.rx.deinit(allocator);
    runPeer(SingleCallHandler, allocator, &handler, addr_ptr[0..addr_len], port, ca_ptr[0..ca_len]) catch return -3;
    if (handler.failed or !handler.done) return -4;

    const reply = decodeReplyPayload(allocator, handler.rx.items) catch return -5;
    defer allocator.free(reply);
    if (reply.len > out_cap) return -6;
    @memcpy(out_ptr[0..reply.len], reply);
    return @intCast(reply.len);
}

/// Borrow request buffers for one authenticated QUIC connection. The caller
/// owns every output buffer. A negative status invalidates the whole batch.
const Call = extern struct {
    service: [*:0]const u8,
    method: [*:0]const u8,
    payload: [*]const u8,
    length: usize,
    raw: bool,
    output: [*]u8,
    capacity: usize,
    written: usize,
};

export fn detonation_nrpc_batch(address: [*:0]const u8, port: u16, ca: [*:0]const u8, auth: [*:0]const u8, calls: [*]Call, count: usize, packet_size: u16) isize {
    if (count == 0 or count > 32 or packet_size < 1200 or packet_size > 8192) return -1;
    const allocator = std.heap.smp_allocator;
    var requests: [32]quic.client.Request = undefined;
    for (calls[0..count], 0..) |c, i| {
        if (c.length > max_frame_payload) return -2;
        requests[i] = .{ .service = std.mem.span(c.service), .method = std.mem.span(c.method), .auth = std.mem.span(auth), .body = c.payload[0..c.length], .codec = if (c.raw) .raw else .json, .deadline_ms = 15000 };
    }
    const replies = quic.client.callBatch(allocator, .{
        .address = std.mem.span(address),
        .port = port,
        .server_name = "localhost",
        .ca_file = std.mem.span(ca),
        .identity = "gateway",
        .timeout_ms = 15000,
        .packet_size = packet_size,
    }, requests[0..count]) catch return -3;
    defer {
        for (replies) |*reply| reply.deinit(allocator);
        allocator.free(replies);
    }
    for (calls[0..count], replies, 0..) |*c, reply, i| {
        const bytes = if (reply.ok()) reply.body else reply.error_code;
        if (bytes.len > c.capacity) return -4;
        @memcpy(c.output[0..bytes.len], bytes);
        c.written = bytes.len;
        if (!reply.ok()) return @intCast(i + 1);
    }
    return 0;
}

test "lz4DecompressBlock round-trips literals and matches" {
    // 10 literals "ABCDEFGHIJ" + match(offset=5, len=5 -> "FGHIJ")
    const compressed = [_]u8{
        (10 << 4) | 1, // 10 literals, match_len = 1 + 4 = 5
        'A',
        'B',
        'C',
        'D',
        'E',
        'F',
        'G',
        'H',
        'I',
        'J',
        5, 0, // offset = 5
    };
    var out: [15]u8 = undefined;
    const n = try lz4DecompressBlock(&compressed, &out);
    try std.testing.expectEqual(@as(usize, 15), n);
    try std.testing.expectEqualStrings("ABCDEFGHIJFGHIJ", &out);
}
