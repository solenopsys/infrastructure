//! ReleaseFast Echo RPS benchmark for `wt` QUIC on 1 core:
//! Tests two patterns to expose architectural limits:
//!   1. Stream-per-request (like NRPC): 1 new bidi QUIC stream per 64B echo request.
//!   2. Persistent multiplexed stream: 64B echo messages over 1 open bidi QUIC stream.
const std = @import("std");
const quic = @import("quic-routine");

pub const std_options: std.Options = .{ .log_level = .err };

var bench_rng = std.Random.ChaCha.init(@splat(7));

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
const datagram_buf_size: usize = 1500;
const msg_size: usize = 64;
const total_requests: usize = 100_000;
const pipeline_depth: usize = 64;

const PeerAddr = @TypeOf(quic.address.ipv4(.{ 10, 0, 0, 1 }, 40000));

const Pair = struct {
    allocator: std.mem.Allocator,
    client: *quic.Connection,
    server: quic.ConnectionManager,
    client_addr: PeerAddr,
    server_addr: PeerAddr,

    fn init(allocator: std.mem.Allocator) !Pair {
        const alpn = [_][]const u8{"revolution-echo"};
        const client = try allocator.create(quic.Connection);
        errdefer allocator.destroy(client);
        try quic.connectInto(client, allocator, "localhost", .{
            .disable_pmtud = true,
            .initial_max_data = 16 * mib,
            .initial_max_stream_data_bidi_local = 8 * mib,
            .initial_max_stream_data_bidi_remote = 8 * mib,
            .initial_max_streams_bidi = 200_000,
        }, .{
            .cert_chain_der = &.{},
            .private_key_bytes = &.{},
            .alpn = &alpn,
            .server_name = "localhost",
            .skip_cert_verify = true,
        }, null);
        errdefer client.deinit();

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
            .initial_max_data = 16 * mib,
            .initial_max_stream_data_bidi_local = 8 * mib,
            .initial_max_stream_data_bidi_remote = 8 * mib,
            .initial_max_streams_bidi = 200_000,
        }, @splat(1), @splat(2));
        errdefer server.deinit();
        server.max_connections = 1;

        const client_addr = quic.address.ipv4(.{ 10, 0, 0, 1 }, 40000);
        const server_addr = quic.address.ipv4(.{ 10, 0, 0, 2 }, 4433);
        client.paths[0].local_addr = client_addr;
        client.paths[0].peer_addr = server_addr;

        var pkt: [datagram_buf_size]u8 = undefined;
        var scratch: [datagram_buf_size]u8 = undefined;
        while (!client.isEstablished() or server.entries.items.len == 0 or !server.entries.items[0].conn.isEstablished()) {
            while (true) {
                const n = try client.send(&pkt);
                if (n == 0) break;
                _ = server.recvDatagram(pkt[0..n], client_addr, server_addr, 0, &scratch);
            }
            if (server.entries.items.len > 0) {
                const sconn = server.entries.items[0].conn;
                while (true) {
                    const n = try sconn.send(&pkt);
                    if (n == 0) break;
                    client.handleDatagram(pkt[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
                }
            }
        }
        return .{
            .allocator = allocator,
            .client = client,
            .server = server,
            .client_addr = client_addr,
            .server_addr = server_addr,
        };
    }

    fn deinit(self: *Pair) void {
        self.server.deinit();
        self.client.deinit();
        self.allocator.destroy(self.client);
    }

    fn pump(self: *Pair, pkt: *[datagram_buf_size]u8, scratch: *[datagram_buf_size]u8) !usize {
        var moved: usize = 0;
        const sconn = self.server.entries.items[0].conn;
        for (0..64) |_| {
            const n = try self.client.send(pkt);
            if (n == 0) break;
            moved += 1;
            _ = self.server.recvDatagram(pkt[0..n], self.client_addr, self.server_addr, 0, scratch);
        }
        for (0..64) |_| {
            const n = try sconn.send(pkt);
            if (n == 0) break;
            moved += 1;
            self.client.handleDatagram(pkt[0..n], .{ .to = self.client_addr, .from = self.server_addr, .datagram_size = n });
        }
        return moved;
    }
};

fn benchPersistentStream(allocator: std.mem.Allocator) !struct { rps: f64, us_per_req: f64, packets: usize } {
    var pair = try Pair.init(allocator);
    defer pair.deinit();
    const sconn = pair.server.entries.items[0].conn;

    var req_buf: [msg_size]u8 = @splat(0x42);
    var pkt: [datagram_buf_size]u8 = undefined;
    var scratch: [datagram_buf_size]u8 = undefined;

    const cstream = try pair.client.openStream();
    const sid = cstream.stream_id;

    const t0 = wt_monotonic_ns();
    var sent: usize = 0;
    var echoed_bytes: usize = 0;
    var packets: usize = 0;
    const target_bytes = total_requests * msg_size;

    while (echoed_bytes < target_bytes) {
        // Fill client send pipeline (up to pipeline_depth requests in flight).
        while (sent < total_requests and (sent * msg_size - echoed_bytes) < pipeline_depth * msg_size) {
            try cstream.send.writeData(&req_buf);
            sent += 1;
        }
        packets += try pair.pump(&pkt, &scratch);

        // Server echo routine: read stream and echo bytes right back.
        if (sconn.streams.getStream(sid)) |sstream| {
            while (sstream.recv.read()) |chunk| {
                defer allocator.free(chunk);
                try sstream.send.writeData(chunk);
            }
        }
        packets += try pair.pump(&pkt, &scratch);

        // Client receives echoed replies.
        while (cstream.recv.read()) |chunk| {
            defer allocator.free(chunk);
            echoed_bytes += chunk.len;
        }
    }

    const elapsed_ns: f64 = @floatFromInt(@max(wt_monotonic_ns() - t0, 1));
    const elapsed_s = elapsed_ns / 1e9;
    return .{
        .rps = @as(f64, @floatFromInt(total_requests)) / elapsed_s,
        .us_per_req = (elapsed_ns / 1000.0) / @as(f64, @floatFromInt(total_requests)),
        .packets = packets,
    };
}

fn benchStreamPerRequest(allocator: std.mem.Allocator) !struct { rps: f64, us_per_req: f64, packets: usize, c_map: usize, s_map: usize } {
    var pair = try Pair.init(allocator);
    defer pair.deinit();
    const sconn = pair.server.entries.items[0].conn;

    var req_buf: [msg_size]u8 = @splat(0x55);
    var pkt: [datagram_buf_size]u8 = undefined;
    var scratch: [datagram_buf_size]u8 = undefined;

    const count: usize = 20_000;
    var in_flight: [pipeline_depth]u64 = @splat(std.math.maxInt(u64));
    var active: usize = 0;

    const t0 = wt_monotonic_ns();
    var sent: usize = 0;
    var done: usize = 0;
    var packets: usize = 0;

    while (done < count) {
        while (sent < count and active < pipeline_depth) {
            const cs = try pair.client.openStream();
            try cs.send.writeData(&req_buf);
            cs.send.close();
            for (&in_flight) |*slot| {
                if (slot.* == std.math.maxInt(u64)) {
                    slot.* = cs.stream_id;
                    break;
                }
            }
            sent += 1;
            active += 1;
        }
        packets += try pair.pump(&pkt, &scratch);

        // Server echoes each incoming bidi stream and closes its send side.
        for (in_flight) |sid| {
            if (sid == std.math.maxInt(u64)) continue;
            if (sconn.streams.getStream(sid)) |ss| {
                if (!ss.send.fin_sent) {
                    while (ss.recv.read()) |chunk| {
                        defer allocator.free(chunk);
                        try ss.send.writeData(chunk);
                    }
                    if (ss.recv.finished) ss.send.close();
                }
            }
        }
        packets += try pair.pump(&pkt, &scratch);

        // Client drains completed echo streams, then reclaims closed streams on both sides.
        for (&in_flight) |*slot| {
            const sid = slot.*;
            if (sid == std.math.maxInt(u64)) continue;
            if (pair.client.streams.getStream(sid)) |cs| {
                while (cs.recv.read()) |chunk| allocator.free(chunk);
                if (cs.recv.finished) {
                    slot.* = std.math.maxInt(u64);
                    active -= 1;
                    done += 1;
                }
            } else {
                slot.* = std.math.maxInt(u64);
                active -= 1;
                done += 1;
            }
        }
        pair.client.streams.drainDisposalQueue();
        sconn.streams.drainDisposalQueue();
    }

    const elapsed_ns: f64 = @floatFromInt(@max(wt_monotonic_ns() - t0, 1));
    const elapsed_s = elapsed_ns / 1e9;
    return .{
        .rps = @as(f64, @floatFromInt(count)) / elapsed_s,
        .us_per_req = (elapsed_ns / 1000.0) / @as(f64, @floatFromInt(count)),
        .packets = packets,
        .c_map = pair.client.streams.streams.count(),
        .s_map = sconn.streams.streams.count(),
    };
}

fn benchFullConnections(allocator: std.mem.Allocator) !struct { cps: f64, us_per_conn: f64 } {
    const alpn = [_][]const u8{"revolution-echo"};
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
    }, @splat(1), @splat(2));
    defer server.deinit();
    server.max_connections = 64;

    const server_addr = quic.address.ipv4(.{ 10, 0, 0, 2 }, 4433);
    var pkt: [datagram_buf_size]u8 = undefined;
    var scratch: [datagram_buf_size]u8 = undefined;
    var req_buf: [msg_size]u8 = @splat(0x77);

    const count: usize = 500;
    const t0 = wt_monotonic_ns();

    for (0..count) |i| {
        const client = try allocator.create(quic.Connection);
        defer allocator.destroy(client);
        try quic.connectInto(client, allocator, "localhost", .{
            .disable_pmtud = true,
        }, .{
            .cert_chain_der = &.{},
            .private_key_bytes = &.{},
            .alpn = &alpn,
            .server_name = "localhost",
            .skip_cert_verify = true,
        }, null);
        defer client.deinit();

        const client_addr = quic.address.ipv4(.{ 10, 0, 0, 1 }, @intCast(40000 + (i % 20000)));
        client.paths[0].local_addr = client_addr;
        client.paths[0].peer_addr = server_addr;

        // 1. Full 1-RTT TLS 1.3 handshake.
        while (!client.isEstablished() or server.entries.items.len == 0 or !server.entries.items[0].conn.isEstablished()) {
            while (true) {
                const n = try client.send(&pkt);
                if (n == 0) break;
                _ = server.recvDatagram(pkt[0..n], client_addr, server_addr, 0, &scratch);
            }
            if (server.entries.items.len > 0) {
                const sconn = server.entries.items[0].conn;
                while (true) {
                    const n = try sconn.send(&pkt);
                    if (n == 0) break;
                    client.handleDatagram(pkt[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
                }
            }
        }

        // 2. Send 1 x 64B echo request + receive reply.
        const sconn = server.entries.items[0].conn;
        const cs = try client.openStream();
        try cs.send.writeData(&req_buf);
        cs.send.close();
        while (!cs.recv.finished) {
            while (true) {
                const n = try client.send(&pkt);
                if (n == 0) break;
                _ = server.recvDatagram(pkt[0..n], client_addr, server_addr, 0, &scratch);
            }
            if (sconn.streams.getStream(cs.stream_id)) |ss| {
                while (ss.recv.read()) |chunk| {
                    defer allocator.free(chunk);
                    try ss.send.writeData(chunk);
                }
                if (ss.recv.finished and !ss.send.fin_sent) ss.send.close();
            }
            while (true) {
                const n = try sconn.send(&pkt);
                if (n == 0) break;
                client.handleDatagram(pkt[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
            }
            while (cs.recv.read()) |chunk| allocator.free(chunk);
        }
        server.removeConnection(server.entries.items[0]);
        server.freeDeadEntries();
    }

    const elapsed_ns: f64 = @floatFromInt(@max(wt_monotonic_ns() - t0, 1));
    const elapsed_s = elapsed_ns / 1e9;
    return .{
        .cps = @as(f64, @floatFromInt(count)) / elapsed_s,
        .us_per_conn = (elapsed_ns / 1000.0) / @as(f64, @floatFromInt(count)),
    };
}

fn benchResumedConnections(allocator: std.mem.Allocator) !struct { cps: f64, us_per_conn: f64 } {
    const alpn = [_][]const u8{"revolution-echo"};
    const Ecdsa = std.crypto.sign.ecdsa.EcdsaP256Sha256;
    const keys = Ecdsa.KeyPair.generate(std.Options.debug_io);
    const private_key = keys.secret_key.toBytes();
    const public_key = keys.public_key.toUncompressedSec1();
    const certificates = [_][]const u8{&public_key};
    const ticket_key: [16]u8 = @splat(0x42);

    var server = quic.ConnectionManager.init(allocator, .{
        .cert_chain_der = &certificates,
        .private_key_bytes = &private_key,
        .alpn = &alpn,
        .ticket_key = ticket_key,
    }, .{
        .disable_pmtud = true,
    }, @splat(1), @splat(2));
    defer server.deinit();
    server.max_connections = 64;

    const server_addr = quic.address.ipv4(.{ 10, 0, 0, 2 }, 4433);
    var pkt: [datagram_buf_size]u8 = undefined;
    var scratch: [datagram_buf_size]u8 = undefined;
    var req_buf: [msg_size]u8 = @splat(0x77);

    // 0. Perform 1 initial handshake to obtain a cached TLS 1.3 SessionTicket (PSK).
    var saved_ticket = blk: {
        const c0 = try allocator.create(quic.Connection);
        defer allocator.destroy(c0);
        try quic.connectInto(c0, allocator, "localhost", .{ .disable_pmtud = true }, .{
            .cert_chain_der = &.{},
            .private_key_bytes = &.{},
            .alpn = &alpn,
            .server_name = "localhost",
            .skip_cert_verify = true,
        }, null);
        defer c0.deinit();
        const addr0 = quic.address.ipv4(.{ 10, 0, 0, 1 }, 39999);
        c0.paths[0].local_addr = addr0;
        c0.paths[0].peer_addr = server_addr;
        while (c0.session_ticket == null) {
            while (true) {
                const n = try c0.send(&pkt);
                if (n == 0) break;
                _ = server.recvDatagram(pkt[0..n], addr0, server_addr, 0, &scratch);
            }
            if (server.entries.items.len > 0) {
                const s0 = server.entries.items[0].conn;
                while (true) {
                    const n = try s0.send(&pkt);
                    if (n == 0) break;
                    c0.handleDatagram(pkt[0..n], .{ .to = addr0, .from = server_addr, .datagram_size = n });
                }
            }
        }
        const t = c0.session_ticket.?;
        server.removeConnection(server.entries.items[0]);
        server.freeDeadEntries();
        break :blk t;
    };

    const count: usize = 1000;
    const t0 = wt_monotonic_ns();
    var t_alloc: i64 = 0;
    var t_hs: i64 = 0;
    var t_echo: i64 = 0;
    var t_free: i64 = 0;

    for (0..count) |i| {
        const ta0 = wt_monotonic_ns();
        const client = try allocator.create(quic.Connection);
        defer allocator.destroy(client);
        try quic.connectInto(client, allocator, "localhost", .{ .disable_pmtud = true }, .{
            .cert_chain_der = &.{},
            .private_key_bytes = &.{},
            .alpn = &alpn,
            .server_name = "localhost",
            .skip_cert_verify = true,
            .session_ticket = &saved_ticket,
        }, null);
        const ta1 = wt_monotonic_ns();
        t_alloc += ta1 - ta0;

        const client_addr = quic.address.ipv4(.{ 10, 0, 0, 1 }, @intCast(40000 + (i % 20000)));
        client.paths[0].local_addr = client_addr;
        client.paths[0].peer_addr = server_addr;

        // Resumed handshake + 64B echo.
        while (!client.isEstablished() or server.entries.items.len == 0 or !server.entries.items[0].conn.isEstablished()) {
            while (true) {
                const n = try client.send(&pkt);
                if (n == 0) break;
                _ = server.recvDatagram(pkt[0..n], client_addr, server_addr, 0, &scratch);
            }
            if (server.entries.items.len > 0) {
                const sconn = server.entries.items[0].conn;
                while (true) {
                    const n = try sconn.send(&pkt);
                    if (n == 0) break;
                    client.handleDatagram(pkt[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
                }
            }
        }
        const ta2 = wt_monotonic_ns();
        t_hs += ta2 - ta1;

        const sconn = server.entries.items[0].conn;
        const cs = try client.openStream();
        try cs.send.writeData(&req_buf);
        cs.send.close();
        while (!cs.recv.finished) {
            while (true) {
                const n = try client.send(&pkt);
                if (n == 0) break;
                _ = server.recvDatagram(pkt[0..n], client_addr, server_addr, 0, &scratch);
            }
            if (sconn.streams.getStream(cs.stream_id)) |ss| {
                while (ss.recv.read()) |chunk| {
                    defer allocator.free(chunk);
                    try ss.send.writeData(chunk);
                }
                if (ss.recv.finished and !ss.send.fin_sent) ss.send.close();
            }
            while (true) {
                const n = try sconn.send(&pkt);
                if (n == 0) break;
                client.handleDatagram(pkt[0..n], .{ .to = client_addr, .from = server_addr, .datagram_size = n });
            }
            while (cs.recv.read()) |chunk| allocator.free(chunk);
        }
        const ta3 = wt_monotonic_ns();
        t_echo += ta3 - ta2;
        client.deinit();
        server.removeConnection(server.entries.items[0]);
        server.freeDeadEntries();
        t_free += wt_monotonic_ns() - ta3;
    }

    std.debug.print(
        "[bench-wt-echo]    sizeof(Connection)={d} KiB | PSK breakdown: alloc={d:.1}us hs={d:.1}us echo={d:.1}us free={d:.1}us\n",
        .{
            @sizeOf(quic.Connection) / kib,
            @as(f64, @floatFromInt(t_alloc)) / (1000.0 * @as(f64, @floatFromInt(count))),
            @as(f64, @floatFromInt(t_hs)) / (1000.0 * @as(f64, @floatFromInt(count))),
            @as(f64, @floatFromInt(t_echo)) / (1000.0 * @as(f64, @floatFromInt(count))),
            @as(f64, @floatFromInt(t_free)) / (1000.0 * @as(f64, @floatFromInt(count))),
        },
    );

    const elapsed_ns: f64 = @floatFromInt(@max(wt_monotonic_ns() - t0, 1));
    const elapsed_s = elapsed_ns / 1e9;
    return .{
        .cps = @as(f64, @floatFromInt(count)) / elapsed_s,
        .us_per_conn = (elapsed_ns / 1000.0) / @as(f64, @floatFromInt(count)),
    };
}

pub fn main() !void {
    const allocator = std.heap.smp_allocator;
    const r1 = try benchPersistentStream(allocator);
    std.debug.print(
        "[bench-wt-echo] 1. Persistent stream (100k x 64B, pipe=64): {d:.0} req/s ({d:.2} us/req, {d} pkts)\n",
        .{ r1.rps, r1.us_per_req, r1.packets },
    );
    const r2 = try benchStreamPerRequest(allocator);
    std.debug.print(
        "[bench-wt-echo] 2. Stream-per-req    ( 20k x 64B, pipe=64): {d:.0} req/s ({d:.2} us/req, {d} pkts, c_map={d}, s_map={d})\n",
        .{ r2.rps, r2.us_per_req, r2.packets, r2.c_map, r2.s_map },
    );
    const r3 = try benchFullConnections(allocator);
    std.debug.print(
        "[bench-wt-echo] 3. Full 1-RTT conns  ( 500 full TLS+echo ): {d:.0} conn/s ({d:.1} us/conn)\n",
        .{ r3.cps, r3.us_per_conn },
    );
    const r4 = try benchResumedConnections(allocator);
    std.debug.print(
        "[bench-wt-echo] 4. PSK resumed conns (1000 PSK TLS+echo  ): {d:.0} conn/s ({d:.1} us/conn)\n",
        .{ r4.cps, r4.us_per_conn },
    );
}

test "wt echo persistent stream works" {
    const r = try benchPersistentStream(std.testing.allocator);
    try std.testing.expect(r.rps > 1000.0);
}
