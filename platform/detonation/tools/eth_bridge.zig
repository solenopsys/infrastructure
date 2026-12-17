//! High-throughput native Zig ReleaseFast UDP <-> QEMU TCP-framed Ethernet bridge.
//! Replaces the slow Python `qemu_wt_forward.py` packet loop with zero-alloc
//! batched forwarding (`TCP_NODELAY`, 4 MiB socket buffers, 64 KiB read chunks).
const std = @import("std");
const posix = std.posix;
const linux = std.os.linux;

const kib: usize = 1024;
const mib: usize = 1024 * kib;
const sock_buf_bytes: c_int = 4 * mib;
const max_udp_payload: usize = 1472;
const eth_ip_udp_header: usize = 42;
const mac_prefix = [5]u8{ 0x52, 0x54, 0x00, 0x44, 0x54 };
const gate_mac = [6]u8{ 0x52, 0x54, 0x00, 0x44, 0x54, 254 };
const client_port_be: u16 = 4435;
const gate_port_be: u16 = 4434;

fn ipv4Checksum(header: *const [20]u8) u16 {
    var sum: u32 = 0;
    var i: usize = 0;
    while (i < 20) : (i += 2) {
        sum += std.mem.readInt(u16, header[i..][0..2], .big);
    }
    while (sum >> 16 != 0) sum = (sum & 0xffff) + (sum >> 16);
    return ~@as(u16, @truncate(sum));
}

pub fn wrapUdpFrame(out: []u8, udp_data: []const u8, node_id: u8) usize {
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
    std.mem.writeInt(u16, out[34..36], client_port_be, .big);
    std.mem.writeInt(u16, out[36..38], gate_port_be, .big);
    std.mem.writeInt(u16, out[38..40], @intCast(udp_data.len + 8), .big);
    std.mem.writeInt(u16, out[40..42], 0, .big);

    @memcpy(out[eth_ip_udp_header..total_len], udp_data);
    return total_len;
}

pub fn unwrapUdpFrame(frame: []const u8, node_id: u8) ?[]const u8 {
    if (frame.len < eth_ip_udp_header) return null;
    if (!std.mem.eql(u8, frame[0..6], &gate_mac)) return null;
    if (!std.mem.eql(u8, frame[6..11], &mac_prefix) or frame[11] != node_id) return null;
    if (std.mem.readInt(u16, frame[34..36], .big) != gate_port_be) return null;
    if (std.mem.readInt(u16, frame[36..38], .big) != client_port_be) return null;
    const udp_len = std.mem.readInt(u16, frame[38..40], .big);
    if (udp_len < 8 or udp_len > frame.len - 34) return null;
    return frame[eth_ip_udp_header..][0 .. udp_len - 8];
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

const unix_sock_path = "/tmp/detonation-kvm-1node/eth.sock";

pub fn main() !void {
    const udp_port_req: u16 = 0;
    const node_id: u8 = 1;

    _ = linux.unlink(unix_sock_path);
    const unix_srv: posix.fd_t = @intCast(linux.socket(posix.AF.UNIX, posix.SOCK.STREAM | posix.SOCK.CLOEXEC, 0));
    defer {
        _ = linux.close(unix_srv);
        _ = linux.unlink(unix_sock_path);
    }
    var unix_addr: posix.sockaddr.un = .{ .family = posix.AF.UNIX, .path = @splat(0) };
    @memcpy(unix_addr.path[0..unix_sock_path.len], unix_sock_path);
    if (linux.errno(linux.bind(unix_srv, @ptrCast(&unix_addr), @sizeOf(posix.sockaddr.un))) != .SUCCESS) return error.BindUnixFailed;
    if (linux.errno(linux.listen(unix_srv, 4)) != .SUCCESS) return error.ListenFailed;

    const udp_fd: posix.fd_t = @intCast(linux.socket(posix.AF.INET, posix.SOCK.DGRAM | posix.SOCK.NONBLOCK | posix.SOCK.CLOEXEC, 0));
    defer _ = linux.close(udp_fd);
    setSockBufs(udp_fd);
    var udp_addr = posix.sockaddr.in{
        .family = posix.AF.INET,
        .port = std.mem.nativeToBig(u16, udp_port_req),
        .addr = std.mem.nativeToBig(u32, 0x7f00_0001),
    };
    if (linux.errno(linux.bind(udp_fd, @ptrCast(&udp_addr), @sizeOf(posix.sockaddr.in))) != .SUCCESS) return error.BindUdpFailed;
    var udp_len: posix.socklen_t = @sizeOf(posix.sockaddr.in);
    _ = linux.getsockname(udp_fd, @ptrCast(&udp_addr), &udp_len);
    const udp_port = std.mem.bigToNative(u16, udp_addr.port);

    var ready_buf: [128]u8 = undefined;
    const ready_msg = try std.fmt.bufPrint(&ready_buf, "READY {s} {d}\n", .{ unix_sock_path, udp_port });
    _ = linux.write(1, ready_msg.ptr, ready_msg.len);

    // Accept QEMU -netdev stream,id=net0,addr.type=unix,addr.path=...
    const conn_rc = linux.accept4(unix_srv, null, null, posix.SOCK.NONBLOCK | posix.SOCK.CLOEXEC);
    if (linux.errno(conn_rc) != .SUCCESS) return error.AcceptFailed;
    const conn: posix.fd_t = @intCast(conn_rc);
    defer _ = linux.close(conn);
    setSockBufs(conn);

    var has_client = false;
    var client_addr: posix.sockaddr.in = undefined;
    var client_len: posix.socklen_t = @sizeOf(posix.sockaddr.in);

    var udp_rx: [max_udp_payload + 64]u8 = undefined;
    var eth_tx_batch: [128 * kib]u8 = undefined;
    var tcp_rx: [128 * kib]u8 = undefined;
    var tcp_rx_len: usize = 0;

    var pfds = [2]posix.pollfd{
        .{ .fd = udp_fd, .events = posix.POLL.IN, .revents = 0 },
        .{ .fd = conn, .events = posix.POLL.IN, .revents = 0 },
    };

    while (true) {
        _ = linux.poll(&pfds, 2, 50);

        // Drain UDP -> single batched TCP write to QEMU (1 syscall per burst instead of 1 per packet).
        if (pfds[0].revents & posix.POLL.IN != 0) {
            var batch_len: usize = 0;
            while (batch_len + 4 + eth_ip_udp_header + max_udp_payload <= eth_tx_batch.len) {
                var from_len: posix.socklen_t = @sizeOf(posix.sockaddr.in);
                var from_addr: posix.sockaddr.in = undefined;
                const rc = linux.recvfrom(udp_fd, &udp_rx, udp_rx.len, 0, @ptrCast(&from_addr), &from_len);
                const err = linux.errno(rc);
                if (err == .AGAIN) break;
                if (err != .SUCCESS) break;
                if (rc > max_udp_payload) continue;
                client_addr = from_addr;
                client_len = from_len;
                has_client = true;
                const flen = wrapUdpFrame(eth_tx_batch[batch_len + 4 ..], udp_rx[0..rc], node_id);
                std.mem.writeInt(u32, eth_tx_batch[batch_len..][0..4], @intCast(flen), .big);
                batch_len += 4 + flen;
            }
            if (batch_len > 0) sendAll(conn, eth_tx_batch[0..batch_len]) catch return;
        }

        // Drain TCP-framed Ethernet from QEMU -> UDP to client in a tight burst.
        if (pfds[1].revents & posix.POLL.IN != 0) {
            while (true) {
                if (tcp_rx_len >= tcp_rx.len) break;
                const rc = linux.recvfrom(conn, tcp_rx[tcp_rx_len..].ptr, tcp_rx.len - tcp_rx_len, 0, null, null);
                const err = linux.errno(rc);
                if (err == .AGAIN) break;
                if (err != .SUCCESS or rc == 0) return;
                tcp_rx_len += rc;

                var consumed: usize = 0;
                while (tcp_rx_len - consumed >= 4) {
                    const flen = std.mem.readInt(u32, tcp_rx[consumed..][0..4], .big);
                    if (tcp_rx_len - consumed < 4 + flen) break;
                    const frame = tcp_rx[consumed + 4 ..][0..flen];
                    consumed += 4 + flen;
                    if (has_client) {
                        if (unwrapUdpFrame(frame, node_id)) |payload| {
                            _ = linux.sendto(udp_fd, payload.ptr, payload.len, 0, @ptrCast(&client_addr), client_len);
                        }
                    }
                }
                if (consumed > 0) {
                    const rem = tcp_rx_len - consumed;
                    if (rem > 0) std.mem.copyForwards(u8, tcp_rx[0..rem], tcp_rx[consumed..tcp_rx_len]);
                    tcp_rx_len = rem;
                }
            }
        }
    }
}

test "wrapUdpFrame and unwrapUdpFrame round-trip Ethernet/IPv4/UDP cleanly" {
    var frame: [eth_ip_udp_header + 64]u8 = undefined;
    const payload = "detonation-fast-bridge";
    const len = wrapUdpFrame(&frame, payload, 1);
    try std.testing.expectEqual(eth_ip_udp_header + payload.len, len);
    // Swap MACs and UDP ports to simulate guest reply direction.
    var reply: [eth_ip_udp_header + 64]u8 = frame;
    @memcpy(reply[0..6], &gate_mac);
    @memcpy(reply[6..11], &mac_prefix);
    reply[11] = 1;
    std.mem.writeInt(u16, reply[34..36], gate_port_be, .big);
    std.mem.writeInt(u16, reply[36..38], client_port_be, .big);
    const unwrapped = unwrapUdpFrame(reply[0..len], 1) orelse return error.UnwrapFailed;
    try std.testing.expectEqualStrings(payload, unwrapped);
}
