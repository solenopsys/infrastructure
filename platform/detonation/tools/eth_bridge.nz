//! High-throughput native Zig ReleaseFast UDP <-> QEMU TCP-framed Ethernet bridge.
//! Provides zero-alloc batched Ethernet forwarding for the QEMU node
//! (`TCP_NODELAY`, 4 MiB socket buffers, 64 KiB read chunks).
const std = @import("std");
const posix = std.posix;
const linux = std.os.linux;

const kib: usize = 1024;
const mib: usize = 1024 * kib;
const sock_buf_bytes: c_int = 4 * mib;
const max_udp_payload: usize = 8 * kib;
const eth_ip_udp_header: usize = 42;
const mac_prefix = [5]u8{ 0x52, 0x54, 0x00, 0x44, 0x54 };
const gate_mac = [6]u8{ 0x52, 0x54, 0x00, 0x44, 0x54, 254 };
const gate_port_be: u16 = 4434;
const max_udp_clients: usize = 64;

fn ipv4Checksum(header: *const [20]u8) u16 {
    var sum: u32 = 0;
    var i: usize = 0;
    while (i < 20) : (i += 2) {
        sum += std.mem.readInt(u16, header[i..][0..2], .big);
    }
    while (sum >> 16 != 0) sum = (sum & 0xffff) + (sum >> 16);
    return ~@as(u16, @truncate(sum));
}

pub fn wrapUdpFrame(out: []u8, udp_data: []const u8, node_id: u8, src_port: u16) usize {
    const total_len = eth_ip_udp_header + udp_data.len;
    @memcpy(out[0..5], &mac_prefix);
    out[5] = node_id;
    @memcpy(out[6..12], &gate_mac);
    std.mem.writeInt(u16, out[12..14], 0x0800, .big);

    // IPv4 header (20 bytes at offset 14..34)
    @memset(out[14..34], 0);
    out[14] = 0x45;
    std.mem.writeInt(u16, out[16..18], @intCast(udp_data.len + 28), .big);
    out[22] = 64; // TTL
    out[23] = 17; // UDP
    out[26..30].* = .{ 10, 44, 0, 254 };
    out[30..34].* = .{ 10, 44, 0, node_id };
    const csum = ipv4Checksum(out[14..34]);
    std.mem.writeInt(u16, out[24..26], csum, .big);

    // UDP header (8 bytes at offset 34..42)
    std.mem.writeInt(u16, out[34..36], src_port, .big);
    std.mem.writeInt(u16, out[36..38], gate_port_be, .big);
    std.mem.writeInt(u16, out[38..40], @intCast(udp_data.len + 8), .big);
    std.mem.writeInt(u16, out[40..42], 0, .big);

    @memcpy(out[eth_ip_udp_header..total_len], udp_data);
    return total_len;
}

pub const UnwrappedUdp = struct {
    payload: []const u8,
    dst_port: u16,
};

pub fn unwrapUdpFrame(frame: []const u8, node_id: u8) ?UnwrappedUdp {
    if (frame.len < eth_ip_udp_header) return null;
    if (!std.mem.eql(u8, frame[0..6], &gate_mac)) return null;
    if (!std.mem.eql(u8, frame[6..11], &mac_prefix) or frame[11] != node_id) return null;
    if (std.mem.readInt(u16, frame[34..36], .big) != gate_port_be) return null;
    const dst_port = std.mem.readInt(u16, frame[36..38], .big);
    if (dst_port == 0) return null;
    const udp_len = std.mem.readInt(u16, frame[38..40], .big);
    if (udp_len < 8 or udp_len > frame.len - 34) return null;
    return .{
        .payload = frame[eth_ip_udp_header..][0 .. udp_len - 8],
        .dst_port = dst_port,
    };
}

fn sendAll(fd: posix.fd_t, data: []const u8) !void {
    var off: usize = 0;
    while (off < data.len) {
        const rc = linux.sendto(fd, data[off..].ptr, data.len - off, linux.MSG.NOSIGNAL, null, 0);
        const err = linux.errno(rc);
        if (err == .AGAIN or err == .INTR) continue;
        if (err != .SUCCESS) return error.SendFailed;
        off += rc;
    }
}

fn setSockBufs(fd: posix.fd_t) void {
    const val = std.mem.asBytes(&sock_buf_bytes);
    _ = linux.setsockopt(fd, posix.SOL.SOCKET, posix.SO.RCVBUF, val.ptr, val.len);
    _ = linux.setsockopt(fd, posix.SOL.SOCKET, posix.SO.SNDBUF, val.ptr, val.len);
}

const max_nodes: usize = 3;
const default_unix_sock_path = "/tmp/detonation-kvm-1node/eth.sock";

const GuestConn = struct {
    fd: posix.fd_t = -1,
    node_id: u8 = 0, // learned from source MAC byte 11 (1..max_nodes)
    rx_buf: [128 * kib]u8 = undefined,
    rx_len: usize = 0,
};

const UdpClient = struct {
    active: bool = false,
    port: u16 = 0,
    addr: posix.sockaddr.in = undefined,
    len: posix.socklen_t = @sizeOf(posix.sockaddr.in),
};

const HostUdp = struct {
    fd: posix.fd_t = -1,
    port: u16 = 0,
    clients: [max_udp_clients]UdpClient = @splat(.{}),
    next_slot: usize = 0,

    fn recordClient(self: *HostUdp, port: u16, addr: posix.sockaddr.in, len: posix.socklen_t) void {
        for (&self.clients) |*c| {
            if (c.active and c.port == port) {
                c.addr = addr;
                c.len = len;
                return;
            }
        }
        const slot = &self.clients[self.next_slot];
        slot.* = .{ .active = true, .port = port, .addr = addr, .len = len };
        self.next_slot = (self.next_slot + 1) % max_udp_clients;
    }

    fn findClient(self: *const HostUdp, port: u16) ?*const UdpClient {
        for (&self.clients) |*c| {
            if (c.active and c.port == port) return c;
        }
        return null;
    }
};

fn forwardToGuest(guests: *[max_nodes]GuestConn, target_node_id: u8, packet: []const u8) void {
    var delivered = false;
    for (guests) |*g| {
        if (g.fd < 0) continue;
        if (g.node_id == target_node_id) {
            sendAll(g.fd, packet) catch {
                _ = linux.close(g.fd);
                g.fd = -1;
                g.node_id = 0;
                g.rx_len = 0;
            };
            delivered = true;
            break;
        }
    }
    if (!delivered) {
        // Target MAC not learned yet — flood to all connected guests.
        for (guests) |*g| {
            if (g.fd < 0) continue;
            sendAll(g.fd, packet) catch {
                _ = linux.close(g.fd);
                g.fd = -1;
                g.node_id = 0;
                g.rx_len = 0;
            };
        }
    }
}

pub fn main(init: std.process.Init.Minimal) !void {
    var args_it = init.args.iterate();
    _ = args_it.next(); // argv[0]
    var sock_path_buf: [108]u8 = @splat(0);
    const sock_path: [:0]const u8 = if (args_it.next()) |s| blk: {
        const n = @min(s.len, sock_path_buf.len - 1);
        @memcpy(sock_path_buf[0..n], s[0..n]);
        sock_path_buf[n] = 0;
        break :blk sock_path_buf[0..n :0];
    } else default_unix_sock_path;

    const num_nodes: usize = if (args_it.next()) |s|
        @max(1, @min(max_nodes, std.fmt.parseInt(usize, s, 10) catch 1))
    else
        1;

    const base_port: u16 = if (args_it.next()) |s|
        std.fmt.parseInt(u16, s, 10) catch 0
    else
        0;

    _ = linux.unlink(sock_path.ptr);
    const unix_srv: posix.fd_t = @intCast(linux.socket(posix.AF.UNIX, posix.SOCK.STREAM | posix.SOCK.NONBLOCK | posix.SOCK.CLOEXEC, 0));
    defer {
        _ = linux.close(unix_srv);
        _ = linux.unlink(sock_path.ptr);
    }
    var unix_addr: posix.sockaddr.un = .{ .family = posix.AF.UNIX, .path = @splat(0) };
    @memcpy(unix_addr.path[0..sock_path.len], sock_path);
    if (linux.errno(linux.bind(unix_srv, @ptrCast(&unix_addr), @sizeOf(posix.sockaddr.un))) != .SUCCESS) return error.BindUnixFailed;
    if (linux.errno(linux.listen(unix_srv, 8)) != .SUCCESS) return error.ListenFailed;

    var udps: [max_nodes]HostUdp = @splat(.{});
    for (0..num_nodes) |i| {
        const fd: posix.fd_t = @intCast(linux.socket(posix.AF.INET, posix.SOCK.DGRAM | posix.SOCK.NONBLOCK | posix.SOCK.CLOEXEC, 0));
        setSockBufs(fd);
        const bind_port: u16 = if (base_port != 0) base_port + @as(u16, @intCast(i)) else 0;
        var udp_addr = posix.sockaddr.in{
            .family = posix.AF.INET,
            .port = std.mem.nativeToBig(u16, bind_port),
            .addr = std.mem.nativeToBig(u32, 0x7f00_0001),
        };
        if (linux.errno(linux.bind(fd, @ptrCast(&udp_addr), @sizeOf(posix.sockaddr.in))) != .SUCCESS) return error.BindUdpFailed;
        var udp_len: posix.socklen_t = @sizeOf(posix.sockaddr.in);
        _ = linux.getsockname(fd, @ptrCast(&udp_addr), &udp_len);
        udps[i].fd = fd;
        udps[i].port = std.mem.bigToNative(u16, udp_addr.port);
    }
    defer for (0..num_nodes) |i| {
        if (udps[i].fd >= 0) _ = linux.close(udps[i].fd);
    };

    var ready_buf: [256]u8 = undefined;
    var ready_w = std.Io.Writer.fixed(&ready_buf);
    try ready_w.print("READY {s}", .{sock_path});
    for (0..num_nodes) |i| try ready_w.print(" {d}", .{udps[i].port});
    try ready_w.writeByte('\n');
    _ = linux.write(1, ready_w.buffered().ptr, ready_w.buffered().len);

    var guests: [max_nodes]GuestConn = @splat(.{});
    defer for (&guests) |*g| {
        if (g.fd >= 0) _ = linux.close(g.fd);
    };

    var udp_rx: [max_udp_payload + 64]u8 = undefined;
    var eth_tx_batch: [128 * kib]u8 = undefined;
    var pfds: [1 + max_nodes + max_nodes]posix.pollfd = undefined;

    while (true) {
        var nfds: usize = 0;
        pfds[nfds] = .{ .fd = unix_srv, .events = posix.POLL.IN, .revents = 0 };
        nfds += 1;

        const udp_start = nfds;
        for (0..num_nodes) |i| {
            pfds[nfds] = .{ .fd = udps[i].fd, .events = posix.POLL.IN, .revents = 0 };
            nfds += 1;
        }

        const guest_start = nfds;
        var guest_map: [max_nodes]usize = undefined;
        var active_guests: usize = 0;
        for (0..max_nodes) |gi| {
            if (guests[gi].fd >= 0) {
                pfds[nfds] = .{ .fd = guests[gi].fd, .events = posix.POLL.IN, .revents = 0 };
                guest_map[active_guests] = gi;
                active_guests += 1;
                nfds += 1;
            }
        }

        _ = linux.poll(&pfds, nfds, 20);

        // Accept new QEMU guest connections.
        if (pfds[0].revents & posix.POLL.IN != 0) {
            while (true) {
                const conn_rc = linux.accept4(unix_srv, null, null, posix.SOCK.NONBLOCK | posix.SOCK.CLOEXEC);
                const err = linux.errno(conn_rc);
                if (err != .SUCCESS) break;
                const conn: posix.fd_t = @intCast(conn_rc);
                setSockBufs(conn);
                var placed = false;
                for (&guests) |*g| {
                    if (g.fd < 0) {
                        g.fd = conn;
                        g.node_id = 0;
                        g.rx_len = 0;
                        placed = true;
                        break;
                    }
                }
                if (!placed) _ = linux.close(conn);
            }
        }

        // Drain host UDP -> batched framed Ethernet to target guest.
        for (0..num_nodes) |i| {
            if (pfds[udp_start + i].revents & posix.POLL.IN == 0) continue;
            const target_id: u8 = @intCast(i + 1);
            var batch_len: usize = 0;
            while (batch_len + 4 + eth_ip_udp_header + max_udp_payload <= eth_tx_batch.len) {
                var from_len: posix.socklen_t = @sizeOf(posix.sockaddr.in);
                var from_addr: posix.sockaddr.in = undefined;
                const rc = linux.recvfrom(udps[i].fd, &udp_rx, udp_rx.len, 0, @ptrCast(&from_addr), &from_len);
                const err = linux.errno(rc);
                if (err == .AGAIN or err != .SUCCESS) break;
                if (rc > max_udp_payload) continue;
                const from_port = std.mem.bigToNative(u16, from_addr.port);
                if (from_port == 0) continue;
                udps[i].recordClient(from_port, from_addr, from_len);
                const flen = wrapUdpFrame(eth_tx_batch[batch_len + 4 ..], udp_rx[0..rc], target_id, from_port);
                std.mem.writeInt(u32, eth_tx_batch[batch_len..][0..4], @intCast(flen), .big);
                batch_len += 4 + flen;
            }
            if (batch_len > 0) forwardToGuest(&guests, target_id, eth_tx_batch[0..batch_len]);
        }

        // Drain guest Ethernet -> host UDP or peer guest L2 switch.
        for (0..active_guests) |ai| {
            if (pfds[guest_start + ai].revents & (posix.POLL.IN | posix.POLL.HUP | posix.POLL.ERR) == 0) continue;
            const gi = guest_map[ai];
            const g = &guests[gi];
            while (g.fd >= 0) {
                if (g.rx_len >= g.rx_buf.len) break;
                const rc = linux.recvfrom(g.fd, g.rx_buf[g.rx_len..].ptr, g.rx_buf.len - g.rx_len, 0, null, null);
                const err = linux.errno(rc);
                if (err == .AGAIN) break;
                if (err != .SUCCESS or rc == 0) {
                    _ = linux.close(g.fd);
                    g.fd = -1;
                    g.node_id = 0;
                    g.rx_len = 0;
                    break;
                }
                g.rx_len += rc;

                var consumed: usize = 0;
                while (g.rx_len - consumed >= 4) {
                    const flen = std.mem.readInt(u32, g.rx_buf[consumed..][0..4], .big);
                    if (flen > 64 * kib) {
                        consumed = g.rx_len;
                        break;
                    }
                    if (g.rx_len - consumed < 4 + flen) break;
                    const framed = g.rx_buf[consumed .. consumed + 4 + flen];
                    const frame = framed[4..];
                    consumed += 4 + flen;

                    // Learn source guest node_id from Ethernet src MAC (52:54:00:44:54:<node_id>).
                    if (frame.len >= 12 and std.mem.eql(u8, frame[6..11], &mac_prefix) and frame[11] >= 1 and frame[11] <= max_nodes) {
                        g.node_id = frame[11];
                    }

                    // Check if destined to host gate_mac (10.44.0.254:<client_port>).
                    if (g.node_id >= 1 and g.node_id <= num_nodes) {
                        if (unwrapUdpFrame(frame, g.node_id)) |pkt| {
                            const u = &udps[g.node_id - 1];
                            if (u.findClient(pkt.dst_port)) |client| {
                                _ = linux.sendto(u.fd, pkt.payload.ptr, pkt.payload.len, 0, @ptrCast(&client.addr), client.len);
                            }
                            continue;
                        }
                    }

                    // Otherwise L2 switch: forward to peer guest(s) (unicast if known, else flood).
                    if (frame.len >= 6 and std.mem.eql(u8, frame[0..5], &mac_prefix) and frame[5] >= 1 and frame[5] <= max_nodes) {
                        const dst_id = frame[5];
                        for (0..max_nodes) |oj| {
                            if (oj == gi or guests[oj].fd < 0) continue;
                            if (guests[oj].node_id == dst_id or guests[oj].node_id == 0) {
                                sendAll(guests[oj].fd, framed) catch {};
                            }
                        }
                    } else {
                        for (0..max_nodes) |oj| {
                            if (oj == gi or guests[oj].fd < 0) continue;
                            sendAll(guests[oj].fd, framed) catch {};
                        }
                    }
                }
                if (consumed > 0) {
                    const rem = g.rx_len - consumed;
                    if (rem > 0) std.mem.copyForwards(u8, g.rx_buf[0..rem], g.rx_buf[consumed..g.rx_len]);
                    g.rx_len = rem;
                }
            }
        }
    }
}

test "wrapUdpFrame and unwrapUdpFrame round-trip Ethernet/IPv4/UDP cleanly" {
    var frame: [eth_ip_udp_header + 64]u8 = undefined;
    const payload = "detonation-fast-bridge";
    const len = wrapUdpFrame(&frame, payload, 1, 54321);
    try std.testing.expectEqual(eth_ip_udp_header + payload.len, len);
    // Swap MACs and UDP ports to simulate guest reply direction.
    var reply: [eth_ip_udp_header + 64]u8 = frame;
    @memcpy(reply[0..6], &gate_mac);
    @memcpy(reply[6..11], &mac_prefix);
    reply[11] = 1;
    std.mem.writeInt(u16, reply[34..36], gate_port_be, .big);
    std.mem.writeInt(u16, reply[36..38], 54321, .big);
    const unwrapped = unwrapUdpFrame(reply[0..len], 1) orelse return error.UnwrapFailed;
    try std.testing.expectEqual(@as(u16, 54321), unwrapped.dst_port);
    try std.testing.expectEqualStrings(payload, unwrapped.payload);
}
