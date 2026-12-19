// IPv4 UDP and ARP adapter for a dedicated Revolution NetworkBus.
// The owner configures a static next-hop MAC (or an exact LAN peer mapping).
const std = @import("std");
const Gateway = @import("gateway.zig");
const Network = @This();
pub const Address = [4]u8;
pub const Mac = [6]u8;
pub const Neighbor = struct { ip: Address, mac: Mac };
ip: Address,
mac: Mac,
next_hop: Mac,
neighbors: []const Neighbor = &.{},
ident: u16 = 0,
dropped: u64 = 0,

fn read(b: []const u8, i: usize) u16 {
    return std.mem.readInt(u16, b[i..][0..2], .big);
}
fn put(b: []u8, i: usize, v: u16) void {
    std.mem.writeInt(u16, b[i..][0..2], v, .big);
}
fn checksum(seed: u32, bytes: []const u8) u16 {
    var sum = seed;
    var i: usize = 0;
    while (i + 1 < bytes.len) : (i += 2) sum += read(bytes, i);
    if (i < bytes.len) sum += @as(u32, bytes[i]) << 8;
    while (sum > 65535) sum = (sum & 65535) + (sum >> 16);
    return ~@as(u16, @intCast(sum));
}
fn pseudo(ipv4: []const u8, len: u16) u32 {
    var sum: u32 = len;
    for (0..4) |i| sum += read(ipv4, 12 + i * 2);
    return sum + 17;
}
pub fn transmit(net: *Network, bus: anytype, d: Gateway.Datagram) bool {
    const dst = switch (d.remote) {
        .ip4 => |v| v,
        else => return false,
    };
    if (d.bytes.len > 1472 or dst.port == 0) return false;
    var frame: [1514]u8 = @splat(0);
    const mac = for (net.neighbors) |p| {
        if (std.mem.eql(u8, &p.ip, &dst.bytes)) break p.mac;
    } else net.next_hop;
    frame[0..6].* = mac;
    frame[6..12].* = net.mac;
    put(&frame, 12, 0x0800);
    const ip = frame[14..34];
    const len: u16 = @intCast(d.bytes.len + 8);
    ip[0] = 0x45;
    put(ip, 2, len + 20);
    put(ip, 4, net.ident);
    net.ident +%= 1;
    put(ip, 6, 0x4000);
    ip[8] = 64;
    ip[9] = 17;
    ip[12..16].* = net.ip;
    ip[16..20].* = dst.bytes;
    put(ip, 10, checksum(0, ip));
    const udp = frame[34..][0..len];
    put(udp, 0, d.local_port);
    put(udp, 2, dst.port);
    put(udp, 4, len);
    @memcpy(udp[8..], d.bytes);
    const check = checksum(pseudo(ip, len), udp);
    put(udp, 6, if (check == 0) 65535 else check);
    return bus.tx.push(frame[0 .. 34 + len]);
}
fn arp(net: *Network, bus: anytype, b: []const u8) void {
    if (b.len < 42 or !std.mem.eql(u8, b[14..22], "\x00\x01\x08\x00\x06\x04\x00\x01") or !std.mem.eql(u8, b[38..42], &net.ip)) return;
    var out = b[0..42].*;
    out[0..6].* = b[6..12].*;
    out[6..12].* = net.mac;
    put(&out, 20, 2);
    out[32..42].* = b[22..32].*;
    out[22..28].* = net.mac;
    out[28..32].* = net.ip;
    if (!bus.tx.push(&out)) net.dropped += 1;
}
pub fn poll(net: *Network, bus: anytype, g: *Gateway, clock: Gateway.Clock, budget: usize) void {
    for (0..budget) |_| {
        const b = bus.rx.pop() orelse break;
        if (b.len < 42) continue;
        if (read(b, 12) == 0x806) {
            net.arp(bus, b);
            continue;
        }
        if (read(b, 12) != 0x800 or b[14] != 0x45 or b[23] != 17 or !std.mem.eql(u8, b[30..34], &net.ip)) continue;
        const ip = b[14..];
        const n = read(ip, 2);
        if (n < 28 or n > ip.len or read(ip, 6) & 0x3fff != 0 or checksum(0, ip[0..20]) != 0) continue;
        const udp = ip[20..n];
        const len = read(udp, 4);
        if (len != udp.len or (read(udp, 6) != 0 and checksum(pseudo(ip, len), udp) != 0)) continue;
        const from: std.Io.net.IpAddress = .{ .ip4 = .{ .bytes = ip[12..16].*, .port = read(udp, 0) } };
        if (udp.len > 1480) continue;
        g.receive(read(udp, 2), from, udp[8..], clock) catch {
            net.dropped += 1;
        };
    }
    g.tick(clock);
}
