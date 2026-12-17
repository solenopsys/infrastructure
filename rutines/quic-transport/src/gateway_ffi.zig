//! Native Zig ReleaseFast C-ABI shared library (`libdetonation_gateway.so`)
//! for high-speed Python/host gateways talking to Detonation over QUIC/NRPC.
//! Eliminates subprocess spawning, repeated QUIC handshakes, and pure-Python LZ4.
const std = @import("std");
const quic = @import("quic-transport");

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

const max_pdf_blocks: usize = 32;

const PdfFetchHandler = struct {
    allocator: std.mem.Allocator,
    auth: []const u8,
    manifest_frame: []const u8,
    phase: enum { manifest, blocks } = .manifest,
    manifest_rx: std.ArrayListUnmanaged(u8) = .empty,
    block_hashes: [max_pdf_blocks][64]u8 = undefined,
    block_count: usize = 0,
    block_rx: [max_pdf_blocks]std.ArrayListUnmanaged(u8) = @splat(.empty),
    stream_to_idx: [max_pdf_blocks]u64 = @splat(std.math.maxInt(u64)),
    completed_blocks: usize = 0,
    failed: bool = false,

    pub const protocol: quic.wt_event_loop.Protocol = .quic;

    fn deinit(self: *@This()) void {
        self.manifest_rx.deinit(self.allocator);
        for (&self.block_rx) |*rx| rx.deinit(self.allocator);
    }

    pub fn onConnected(self: *@This(), session: *quic.ClientSession) void {
        const stream = session.openStream() catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.writeStream(stream, self.manifest_frame) catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        session.closeQuicStream(stream);
    }

    fn parseBlocksAndStart(self: *@This(), session: *quic.ClientSession) !void {
        const payload = try decodeReplyPayload(self.allocator, self.manifest_rx.items);
        defer self.allocator.free(payload);
        // Find `"blocks":[` and extract 64-hex-char hashes.
        const marker = "\"blocks\":[";
        const pos = std.mem.indexOf(u8, payload, marker) orelse return error.MissingBlocks;
        var i = pos + marker.len;
        while (i < payload.len and payload[i] != ']') {
            if (payload[i] == '"') {
                i += 1;
                if (i + 64 <= payload.len and self.block_count < max_pdf_blocks) {
                    @memcpy(&self.block_hashes[self.block_count], payload[i..][0..64]);
                    self.block_count += 1;
                }
                while (i < payload.len and payload[i] != '"') : (i += 1) {}
                if (i < payload.len) i += 1;
            } else {
                i += 1;
            }
        }
        if (self.block_count == 0) return error.EmptyManifest;
        self.phase = .blocks;
        // Pipeline ALL mosaic.get requests over the SAME open QUIC connection!
        for (0..self.block_count) |idx| {
            var rid_buf: [24]u8 = undefined;
            const rid = try std.fmt.bufPrint(&rid_buf, "blk-{d}", .{idx});
            var body_buf: [96]u8 = undefined;
            const body = try std.fmt.bufPrint(&body_buf, "[\"{s}\"]", .{self.block_hashes[idx]});
            const frame = try encodeNrpcFrame(self.allocator, rid, self.auth, "mosaic", "get", body);
            defer self.allocator.free(frame);
            const stream = try session.openStream();
            self.stream_to_idx[idx] = stream;
            try session.writeStream(stream, frame);
            session.closeQuicStream(stream);
        }
    }

    pub fn onStreamData(self: *@This(), session: *quic.ClientSession, sid: u64, data: []const u8, fin: bool) void {
        if (self.phase == .manifest) {
            if (data.len > 0) {
                self.manifest_rx.appendSlice(self.allocator, data) catch {
                    self.failed = true;
                    session.closeConnection();
                    return;
                };
            }
            if (fin) {
                self.parseBlocksAndStart(session) catch {
                    self.failed = true;
                    session.closeConnection();
                };
            }
            return;
        }
        var target: ?usize = null;
        for (0..self.block_count) |idx| {
            if (self.stream_to_idx[idx] == sid) {
                target = idx;
                break;
            }
        }
        const idx = target orelse return;
        if (data.len > 0) {
            self.block_rx[idx].appendSlice(self.allocator, data) catch {
                self.failed = true;
                session.closeConnection();
                return;
            };
        }
        if (fin) {
            self.completed_blocks += 1;
            if (self.completed_blocks >= self.block_count) {
                session.closeConnection();
            }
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

export fn detonation_fetch_pdf(
    addr_ptr: [*]const u8,
    addr_len: usize,
    port: u16,
    ca_ptr: [*]const u8,
    ca_len: usize,
    auth_ptr: [*]const u8,
    auth_len: usize,
    sha_ptr: [*]const u8,
    sha_len: usize,
    out_ptr: [*]u8,
    out_cap: usize,
) isize {
    const allocator = std.heap.smp_allocator;
    const auth = auth_ptr[0..auth_len];
    var body_buf: [128]u8 = undefined;
    const body = std.fmt.bufPrint(&body_buf, "[\"{s}\"]", .{sha_ptr[0..sha_len]}) catch return -2;
    const manifest_frame = encodeNrpcFrame(allocator, "mf-0", auth, "datasheets", "manifest", body) catch return -2;
    defer allocator.free(manifest_frame);

    var handler: PdfFetchHandler = .{
        .allocator = allocator,
        .auth = auth,
        .manifest_frame = manifest_frame,
    };
    defer handler.deinit();

    runPeer(PdfFetchHandler, allocator, &handler, addr_ptr[0..addr_len], port, ca_ptr[0..ca_len]) catch return -3;
    if (handler.failed or handler.block_count == 0 or handler.completed_blocks < handler.block_count) return -4;

    const b64_dec = std.base64.standard.Decoder;
    var total_out: usize = 0;
    for (0..handler.block_count) |idx| {
        const reply = decodeReplyPayload(allocator, handler.block_rx[idx].items) catch return -5;
        defer allocator.free(reply);
        const marker = "\"data\":\"";
        const start_pos = (std.mem.indexOf(u8, reply, marker) orelse return -6) + marker.len;
        const end_pos = std.mem.indexOfScalarPos(u8, reply, start_pos, '"') orelse return -6;
        const b64_slice = reply[start_pos..end_pos];
        const raw_len_est = b64_dec.calcSizeForSlice(b64_slice) catch return -7;
        const raw_blk = allocator.alloc(u8, raw_len_est) catch return -8;
        defer allocator.free(raw_blk);
        b64_dec.decode(raw_blk, b64_slice) catch return -9;
        if (raw_blk.len < 8) return -10;
        const comp_len = std.mem.readInt(u32, raw_blk[0..4], .little);
        const expected_raw = std.mem.readInt(u32, raw_blk[4..8], .little);
        if (8 + comp_len > raw_blk.len or total_out + expected_raw > out_cap) return -11;
        const written = lz4DecompressBlock(raw_blk[8..][0..comp_len], out_ptr[total_out..][0..expected_raw]) catch return -12;
        if (written != expected_raw) return -13;
        total_out += written;
    }
    return @intCast(total_out);
}

test "lz4DecompressBlock round-trips literals and matches" {
    // 10 literals "ABCDEFGHIJ" + match(offset=5, len=5 -> "FGHIJ")
    const compressed = [_]u8{
        (10 << 4) | 1, // 10 literals, match_len = 1 + 4 = 5
        'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J',
        5, 0, // offset = 5
    };
    var out: [15]u8 = undefined;
    const n = try lz4DecompressBlock(&compressed, &out);
    try std.testing.expectEqual(@as(usize, 15), n);
    try std.testing.expectEqualStrings("ABCDEFGHIJFGHIJ", &out);
}
