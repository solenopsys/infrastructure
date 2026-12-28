//! ReleaseFast throughput benchmark for `wt` QUIC:
//! Measures raw `wt` Client <-> Server transfer of 64 x 1 MiB (64 MiB) blocks
//! on one machine (no Python proxy, no Base64, no JSON).
const std = @import("std");
const quic = @import("quic-routine");

var bench_rng = std.Random.ChaCha.init(@splat(1));

export fn wt_monotonic_ns() callconv(.c) i64 {
    var ts: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * std.time.ns_per_s + ts.nsec;
}

export fn wt_realtime_seconds() callconv(.c) i64 {
    var ts: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.REALTIME, &ts);
    return ts.sec;
}

export fn wt_random_bytes(ptr: [*]u8, len: usize) callconv(.c) void {
    bench_rng.fill(ptr[0..len]);
}

const kib: usize = 1024;
const mib: usize = 1024 * kib;
const block_size: usize = 1 * mib;
const block_count: usize = 64;
const total_bytes: usize = block_size * block_count;
const datagram_buf_size: usize = 8 * kib + 64;

fn runBench(allocator: std.mem.Allocator) !struct { mib_per_sec: f64, elapsed_s: f64, packets: usize } {
    const alpn = [_][]const u8{"detonation-bench"};
    const client = try allocator.create(quic.Connection);
    defer allocator.destroy(client);
    try quic.connectInto(client, allocator, "localhost", .{
        .disable_pmtud = true,
        .initial_max_packet_size = 8 * kib,
        .initial_max_data = 16 * mib,
        .initial_max_stream_data_bidi_local = 8 * mib,
        .initial_max_stream_data_bidi_remote = 8 * mib,
    }, .{
        .cert_chain_der = &.{},
        .private_key_bytes = &.{},
        .alpn = &alpn,
        .server_name = "localhost",
        .skip_cert_verify = true,
    }, null);
    defer client.deinit();

    const Ecdsa = std.crypto.sign.ecdsa.EcdsaP256Sha256;
    const keys = Ecdsa.KeyPair.generate(std.Options.debug_io);
    const private_key = keys.secret_key.toBytes();
    const public_key = keys.public_key.toUncompressedSec1();
    const certificates = [_][]const u8{&public_key};
    var server = quic.ConnectionManager.init(allocator, .{
        .cert_chain_der = &certificates,
        .private_key_bytes = &private_key,
        .alpn = &alpn,
    }, .{
        .disable_pmtud = true,
        .initial_max_packet_size = 8 * kib,
        .initial_max_data = 16 * mib,
        .initial_max_stream_data_bidi_local = 8 * mib,
        .initial_max_stream_data_bidi_remote = 8 * mib,
    }, @splat(1), @splat(2));
    defer server.deinit();
    server.max_connections = 1;

    const client_addr = quic.address.ipv4(.{ 10, 0, 0, 1 }, 40000);
    const server_addr = quic.address.ipv4(.{ 10, 0, 0, 2 }, 4433);
    client.paths[0].local_addr = client_addr;
    client.paths[0].peer_addr = server_addr;

    var pkt_buf: [datagram_buf_size]u8 = undefined;
    var scratch: [datagram_buf_size]u8 = undefined;

    // 1. Complete TLS 1.3 handshake before starting the transfer timer.
    while (!client.isEstablished() or server.entries.items.len == 0 or !server.entries.items[0].conn.isEstablished()) {
        while (true) {
            const n = try client.send(&pkt_buf);
            if (n == 0) break;
            _ = server.recvDatagram(pkt_buf[0..n], client_addr, server_addr, 0, &scratch);
        }
        if (server.entries.items.len > 0) {
            const sconn = server.entries.items[0].conn;
            while (true) {
                const n = try sconn.send(&pkt_buf);
                if (n == 0) break;
                client.handleDatagram(pkt_buf[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
            }
        }
    }

    const payload = try allocator.alloc(u8, block_size);
    defer allocator.free(payload);
    @memset(payload, 0x5a);

    const sconn = server.entries.items[0].conn;
    const stream = try client.openStream();
    const sid = stream.stream_id;

    var ts_start: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts_start);

    var sent_blocks: usize = 0;
    var received_bytes: usize = 0;
    var packets: usize = 0;

    while (received_bytes < total_bytes) {
        if (sent_blocks < block_count and (sent_blocks * block_size - received_bytes) < 2 * mib) {
            try stream.send.writeData(payload);
            sent_blocks += 1;
            if (sent_blocks == block_count) stream.send.close();
        }
        var burst: usize = 0;
        while (burst < 64) : (burst += 1) {
            const n = try client.send(&pkt_buf);
            if (n == 0) break;
            packets += 1;
            _ = server.recvDatagram(pkt_buf[0..n], client_addr, server_addr, 0, &scratch);
        }
        if (sconn.streams.getStream(sid)) |srv_stream| {
            while (srv_stream.recv.read()) |chunk| {
                received_bytes += chunk.len;
                allocator.free(chunk);
            }
        }
        var ack_burst: usize = 0;
        while (ack_burst < 16) : (ack_burst += 1) {
            const n = try sconn.send(&pkt_buf);
            if (n == 0) break;
            client.handleDatagram(pkt_buf[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
        }
    }

    var ts_end: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts_end);
    const elapsed_ns: u64 = @intCast((@as(i128, ts_end.sec) - ts_start.sec) * std.time.ns_per_s + (ts_end.nsec - ts_start.nsec));
    const elapsed_s = @as(f64, @floatFromInt(@max(elapsed_ns, 1))) / @as(f64, @floatFromInt(std.time.ns_per_s));
    const total_mib = @as(f64, @floatFromInt(received_bytes)) / @as(f64, @floatFromInt(mib));
    return .{ .mib_per_sec = total_mib / elapsed_s, .elapsed_s = elapsed_s, .packets = packets };
}

pub fn main() !void {
    const res = try runBench(std.heap.smp_allocator);
    std.debug.print(
        "[bench-wt] 64 x 1 MiB over native wt QUIC: {d:.1} MiB/s ({d:.2} GiB/s) in {d:.3}s ({d} packets)\n",
        .{ res.mib_per_sec, res.mib_per_sec / 1024.0, res.elapsed_s, res.packets },
    );
}

test "wt QUIC native throughput benchmark runs cleanly" {
    const res = try runBench(std.testing.allocator);
    try std.testing.expect(res.mib_per_sec > 0);
}
