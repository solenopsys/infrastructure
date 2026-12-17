//! Native Zig ReleaseFast benchmark client: streams N x 1 MiB raw binary
//! BuddyBlocks via `mosaic.put_raw` over 1 persistent QUIC connection into a
//! live Detonation KVM node (0 Python, 0 Base64, 0 JSON).
const std = @import("std");
const quic = @import("quic-transport");

const kib: usize = 1024;
const mib: usize = 1024 * kib;
const block_size: usize = 1 * mib;
const block_count: usize = 256;

const RawBatchHandler = struct {
    allocator: std.mem.Allocator,
    frames: []const []const u8,
    expected: *const [block_count][64]u8,
    replies: [block_count]std.ArrayList(u8) = @splat(.empty),
    completed: [block_count]bool = @splat(false),
    index: usize = 0,
    ok_count: usize = 0,
    failed: bool = false,
    started_ns: i64 = 0,
    finished_ns: i64 = 0,

    pub const protocol: quic.wt_event_loop.Protocol = .quic;

    fn monoNs() i64 {
        var ts: std.posix.timespec = undefined;
        _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
        return @as(i64, ts.sec) * std.time.ns_per_s + ts.nsec;
    }

    const pipeline_depth: usize = 8;

    fn pumpPipeline(self: *@This(), session: *quic.ClientSession) void {
        while (self.index < self.frames.len and (self.index - self.ok_count) < pipeline_depth) {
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
            self.index += 1;
        }
        if (self.ok_count >= self.frames.len) {
            self.finished_ns = monoNs();
            session.closeConnection();
        }
    }

    pub fn onConnected(self: *@This(), session: *quic.ClientSession) void {
        self.started_ns = monoNs();
        self.pumpPipeline(session);
    }

    pub fn onStreamData(self: *@This(), session: *quic.ClientSession, sid: u64, data: []const u8, fin: bool) void {
        self.receive(session, sid, data, fin) catch {
            self.failed = true;
            session.closeConnection();
        };
    }

    fn receive(self: *@This(), session: *quic.ClientSession, sid: u64, data: []const u8, fin: bool) !void {
        if (sid % 4 != 0 or sid / 4 >= self.index) return error.InvalidStream;
        const i: usize = @intCast(sid / 4);
        const reply = &self.replies[i];
        if (self.completed[i] or data.len > 4096 - reply.items.len) return error.InvalidReply;
        try reply.appendSlice(self.allocator, data);
        if (!fin) return;
        const frame = (try quic.Frame.decode(reply.items, .{})) orelse return error.IncompleteFrame;
        const env = try quic.envelope.decode(frame.message.envelope);
        if (frame.consumed != reply.items.len or env.kind != .response) return error.RequestFailed;
        const hash = extractJsonField(frame.message.payload, "hash") orelse return error.MissingDigest;
        if (!std.mem.eql(u8, hash, &self.expected[i])) return error.WrongDigest;
        self.completed[i] = true;
        self.ok_count += 1;
        self.pumpPipeline(session);
    }
};

fn extractJsonField(json: []const u8, key: []const u8) ?[]const u8 {
    var needle_buf: [64]u8 = undefined;
    const needle = std.fmt.bufPrint(&needle_buf, "\"{s}\":", .{key}) catch return null;
    const pos = std.mem.indexOf(u8, json, needle) orelse return null;
    var i = pos + needle.len;
    while (i < json.len and (json[i] == ' ' or json[i] == '\t' or json[i] == '\n')) : (i += 1) {}
    if (i >= json.len) return null;
    if (json[i] == '"') {
        i += 1;
        const start = i;
        while (i < json.len and json[i] != '"') : (i += 1) {}
        return json[start..i];
    }
    const start = i;
    while (i < json.len and json[i] >= '0' and json[i] <= '9') : (i += 1) {}
    return json[start..i];
}

pub fn main() !void {
    const allocator = std.heap.smp_allocator;
    const path = @import("bench_options").profile ++ "\x00";
    const fd = std.os.linux.open(@ptrCast(path.ptr), .{ .ACCMODE = .RDONLY }, 0);
    if (std.os.linux.errno(fd) != .SUCCESS) return error.ProfileNotFound;
    defer _ = std.os.linux.close(@intCast(fd));
    var prof_buf: [4096]u8 = undefined;
    const n = std.os.linux.read(@intCast(fd), &prof_buf, prof_buf.len);
    const prof = prof_buf[0..n];

    const port_str = extractJsonField(prof, "port") orelse return error.MissingPort;
    const port = try std.fmt.parseInt(u16, port_str, 10);
    const ca_file = extractJsonField(prof, "ca_file") orelse return error.MissingCaFile;
    const auth = extractJsonField(prof, "auth") orelse return error.MissingAuth;

    var expected: [block_count][64]u8 = undefined;
    // Pre-build 256 x 1 MiB binary NRPC frames (`mosaic.put_raw`, 0 Base64, 0 JSON).
    const frames = try allocator.alloc([]u8, block_count);
    defer {
        for (frames) |f| allocator.free(f);
        allocator.free(frames);
    }
    const raw_body = try allocator.alloc(u8, 1 + block_size);
    defer allocator.free(raw_body);
    raw_body[0] = 1; // replicas = 1

    for (0..block_count) |i| {
        @memset(raw_body[1..], @truncate(i + 1));
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(raw_body[1..], &hash, .{});
        expected[i] = std.fmt.bytesToHex(hash, .lower);
        var rid_buf: [32]u8 = undefined;
        const rid = try std.fmt.bufPrint(&rid_buf, "kvm-raw-{d}", .{i});
        const env = quic.Envelope{
            .kind = .request,
            .request_id = rid,
            .to = .{ .target = "services", .service = "mosaic" },
            .from = .{ .target = "bench-kvm", .service = "mosaic" },
            .method = "put_raw",
            .auth = auth,
            .codec = .raw,
            .deadline_ms = 15_000,
        };
        const env_bytes = try quic.envelope.encodeAlloc(allocator, &env);
        defer allocator.free(env_bytes);
        frames[i] = try quic.Frame.encodeAlloc(allocator, .{ .envelope = env_bytes, .payload = raw_body }, .{
            .max_envelope_bytes = 64 * kib,
            .max_payload_bytes = 2 * mib,
        });
    }

    var handler: RawBatchHandler = .{ .allocator = allocator, .frames = frames, .expected = &expected };
    defer for (&handler.replies) |*reply| reply.deinit(allocator);
    const Peer = quic.Peer(RawBatchHandler);
    var peer = try Peer.init(allocator, &handler, .{
        .address = "127.0.0.1",
        .port = port,
        .server_name = "localhost",
        .alpn = "solenopsys-rpc/1",
        .ca = .{ .file = ca_file },
        .conn_config = .{
            .disable_pmtud = true,
            .initial_max_packet_size = 8 * kib,
            .max_idle_timeout = 15_000,
            .initial_max_data = 16 * mib,
            .initial_max_stream_data_bidi_local = 8 * mib,
            .initial_max_stream_data_bidi_remote = 8 * mib,
        },
    });
    defer peer.deinit();
    try peer.run();
    if (handler.failed or handler.ok_count != block_count) return error.UnconfirmedWrite;

    const elapsed_ns = @max(handler.finished_ns - handler.started_ns, 1);
    const elapsed_s = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(std.time.ns_per_s));
    const total_mib = @as(f64, @floatFromInt(handler.ok_count * block_size)) / @as(f64, @floatFromInt(mib));
    std.debug.print(
        "[bench-kvm] {d}/{d} x 1 MiB binary mosaic.put_raw into x86_64 KVM: {d:.1} MiB/s ({d:.3}s, {d:.2} ms/block)\n",
        .{ handler.ok_count, block_count, total_mib / elapsed_s, elapsed_s, (elapsed_s * 1000.0) / @as(f64, @floatFromInt(@max(handler.ok_count, 1))) },
    );
}

test "extractJsonField parses management.json fields" {
    const sample = "{\"port\": 43210, \"auth\": \"abcd1234\"}";
    try std.testing.expectEqualStrings("43210", extractJsonField(sample, "port").?);
    try std.testing.expectEqualStrings("abcd1234", extractJsonField(sample, "auth").?);
}
