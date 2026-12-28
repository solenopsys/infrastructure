//! Live x86_64 KVM Revolution Echo RPS benchmark over `wt` QUIC:
//! Measures sustained req/s through:
//!   Host Zig ReleaseFast -> UDP -> AF_UNIX eth-bridge -> QEMU x86_64 KVM VirtIO-net
//!   -> Revolution baremetal reactor -> quic_mesh -> gates (`wt` QUIC) -> Echo -> back.
const std = @import("std");
const quic = @import("quic-transport");

const kib: usize = 1024;
const mib: usize = 1024 * kib;
const msg_size: usize = 64;
const total_requests: usize = 100_000;
const target_bytes: usize = total_requests * msg_size;
const batch_msgs: usize = 64;
const batch_bytes: usize = batch_msgs * msg_size;
const max_in_flight_bytes: usize = 256 * kib;

fn monoNs() i64 {
    var ts: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * std.time.ns_per_s + ts.nsec;
}

const PersistentEchoHandler = struct {
    stream_id: u64 = 0,
    sent_bytes: usize = 0,
    recv_bytes: usize = 0,
    started_ns: i64 = 0,
    finished_ns: i64 = 0,
    failed: bool = false,
    batch_buf: [batch_bytes]u8 = undefined,

    pub const protocol: quic.wt_event_loop.Protocol = .quic;

    fn pump(self: *@This(), session: *quic.ClientSession) void {
        while (self.sent_bytes < target_bytes and (self.sent_bytes - self.recv_bytes) < max_in_flight_bytes) {
            const rem = target_bytes - self.sent_bytes;
            const n = @min(rem, self.batch_buf.len);
            if (self.sent_bytes == 0) {
                @memcpy(self.batch_buf[0..4], "ECHO");
            } else {
                @memcpy(self.batch_buf[0..4], "PING");
            }
            session.writeStream(self.stream_id, self.batch_buf[0..n]) catch {
                self.failed = true;
                session.closeConnection();
                return;
            };
            self.sent_bytes += n;
            if (self.sent_bytes >= target_bytes) {
                session.closeQuicStream(self.stream_id);
            }
        }
    }

    pub fn onConnected(self: *@This(), session: *quic.ClientSession) void {
        @memset(&self.batch_buf, 0x41);
        self.stream_id = session.openStream() catch {
            self.failed = true;
            session.closeConnection();
            return;
        };
        self.started_ns = monoNs();
        self.pump(session);
    }

    pub fn onStreamData(self: *@This(), session: *quic.ClientSession, _: u64, data: []const u8, fin: bool) void {
        self.recv_bytes += data.len;
        if (self.recv_bytes >= target_bytes or fin) {
            self.finished_ns = monoNs();
            session.closeConnection();
            return;
        }
        self.pump(session);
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
    const path = "/tmp/detonation-kvm-1node/management.json";
    const fd = std.os.linux.open(path, .{ .ACCMODE = .RDONLY }, 0);
    if (std.os.linux.errno(fd) != .SUCCESS) return error.ProfileNotFound;
    defer _ = std.os.linux.close(@intCast(fd));
    var prof_buf: [4096]u8 = undefined;
    const n = std.os.linux.read(@intCast(fd), &prof_buf, prof_buf.len);
    const prof = prof_buf[0..n];

    const port_str = extractJsonField(prof, "port") orelse return error.MissingPort;
    const port = try std.fmt.parseInt(u16, port_str, 10);
    const ca_file = extractJsonField(prof, "ca_file") orelse return error.MissingCaFile;

    var handler: PersistentEchoHandler = .{};
    const Peer = quic.Peer(PersistentEchoHandler);
    var peer = try Peer.init(allocator, &handler, .{
        .address = "127.0.0.1",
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

    const elapsed_ns = @max(handler.finished_ns - handler.started_ns, 1);
    const elapsed_s = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(std.time.ns_per_s));
    const reqs_done = handler.recv_bytes / msg_size;
    const rps = @as(f64, @floatFromInt(reqs_done)) / elapsed_s;
    const mib_s = (@as(f64, @floatFromInt(handler.recv_bytes * 2)) / @as(f64, @floatFromInt(mib))) / elapsed_s;
    std.debug.print(
        "[bench-kvm-echo] Revolution x86_64 KVM Echo ({d} x {d}B): {d:.0} req/s ({d:.2} us/req, {d:.1} MiB/s bi-dir, {d:.3}s)\n",
        .{ reqs_done, msg_size, rps, (elapsed_s * 1e6) / @as(f64, @floatFromInt(@max(reqs_done, 1))), mib_s, elapsed_s },
    );
}

test "extractJsonField parses port" {
    try std.testing.expectEqualStrings("12345", extractJsonField("{\"port\": 12345}", "port").?);
}
