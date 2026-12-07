//! Compact Multiaddr string/parser subset for the P2P protocols in this folder.
//! Protocol identifiers and address syntax follow the vendored multiaddr-zig
//! sources (MIT); this type intentionally contains only WT's required forms.

const std = @import("std");
const PeerId = @import("primitives/peer_id.zig").PeerId;

pub const Error = error{ InvalidAddress, InvalidProtocol, InvalidPeerId };

pub const Protocol = union(enum) {
    Ip4: std.Io.net.Ip4Address,
    Ip6: std.Io.net.Ip6Address,
    Tcp: u16,
    Udp: u16,
    Dns: []const u8,
    Dns4: []const u8,
    Dns6: []const u8,
    Dnsaddr: []const u8,
    Quic,
    QuicV1,
    P2pCircuit,
    WebTransport,
    Tls,
    Ws,
    Wss,
    Http,
    Https,
    P2P: PeerId,
    Other: struct { name: []const u8, value: ?[]const u8 },

    fn name(self: Protocol) []const u8 {
        return switch (self) {
            .Ip4 => "ip4",
            .Ip6 => "ip6",
            .Tcp => "tcp",
            .Udp => "udp",
            .Dns => "dns",
            .Dns4 => "dns4",
            .Dns6 => "dns6",
            .Dnsaddr => "dnsaddr",
            .Quic => "quic",
            .QuicV1 => "quic-v1",
            .P2pCircuit => "p2p-circuit",
            .WebTransport => "webtransport",
            .Tls => "tls",
            .Ws => "ws",
            .Wss => "wss",
            .Http => "http",
            .Https => "https",
            .P2P => "p2p",
            .Other => |other| other.name,
        };
    }
};

pub const Multiaddr = struct {
    allocator: std.mem.Allocator,
    protocols: std.ArrayList(Protocol) = .empty,

    pub fn init(allocator: std.mem.Allocator) Multiaddr {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Multiaddr) void {
        for (self.protocols.items) |protocol| switch (protocol) {
            .Dns, .Dns4, .Dns6 => |s| self.allocator.free(s),
            .Other => |other| {
                self.allocator.free(other.name);
                if (other.value) |s| self.allocator.free(s);
            },
            else => {},
        };
        self.protocols.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn push(self: *Multiaddr, protocol: Protocol) std.mem.Allocator.Error!void {
        const owned = switch (protocol) {
            .Dns => |s| Protocol{ .Dns = try self.allocator.dupe(u8, s) },
            .Dns4 => |s| Protocol{ .Dns4 = try self.allocator.dupe(u8, s) },
            .Dns6 => |s| Protocol{ .Dns6 = try self.allocator.dupe(u8, s) },
            .Dnsaddr => |s| Protocol{ .Dnsaddr = try self.allocator.dupe(u8, s) },
            .Other => |other| Protocol{ .Other = .{
                .name = try self.allocator.dupe(u8, other.name),
                .value = if (other.value) |s| try self.allocator.dupe(u8, s) else null,
            } },
            else => protocol,
        };
        try self.protocols.append(self.allocator, owned);
    }

    pub fn fromString(allocator: std.mem.Allocator, text: []const u8) (Error || std.mem.Allocator.Error)!Multiaddr {
        if (text.len == 0 or text[0] != '/') return error.InvalidAddress;
        var result = Multiaddr.init(allocator);
        errdefer result.deinit();
        var tokens = std.mem.splitScalar(u8, text[1..], '/');
        while (tokens.next()) |protocol_name| {
            if (protocol_name.len == 0) return error.InvalidAddress;
            const value = if (isValueProtocol(protocol_name)) tokens.next() orelse return error.InvalidAddress else null;
            try result.push(try parseProtocol(protocol_name, value));
        }
        return result;
    }

    pub fn iterator(self: *const Multiaddr) ProtocolIterator {
        return .{ .protocols = self.protocols.items };
    }

    pub fn toString(self: *const Multiaddr, allocator: std.mem.Allocator) (std.mem.Allocator.Error || Error)![]u8 {
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(allocator);
        for (self.protocols.items) |protocol| {
            try out.append(allocator, '/');
            try out.appendSlice(allocator, protocol.name());
            switch (protocol) {
                .Ip4 => |ip| try appendIp4(&out, allocator, ip.bytes),
                .Ip6 => |ip| try appendIp6(&out, allocator, ip.bytes),
                .Tcp, .Udp => |port| try appendPort(&out, allocator, port),
                .Dns, .Dns4, .Dns6, .Dnsaddr => |host| try appendValue(&out, allocator, host),
                .P2P => |peer| {
                    var peer_text: [96]u8 = undefined;
                    const encoded = peer.toBase58(&peer_text) catch return error.InvalidPeerId;
                    try appendValue(&out, allocator, encoded);
                },
                .Other => |other| if (other.value) |value| try appendValue(&out, allocator, value),
                else => {},
            }
        }
        return out.toOwnedSlice(allocator);
    }
};

pub const ProtocolIterator = struct {
    protocols: []const Protocol,
    index: usize = 0,

    pub fn next(self: *ProtocolIterator) ?Protocol {
        if (self.index == self.protocols.len) return null;
        defer self.index += 1;
        return self.protocols[self.index];
    }
};

fn isValueProtocol(name: []const u8) bool {
    return std.mem.eql(u8, name, "ip4") or std.mem.eql(u8, name, "ip6") or
        std.mem.eql(u8, name, "tcp") or std.mem.eql(u8, name, "udp") or
        std.mem.eql(u8, name, "dns") or std.mem.eql(u8, name, "dns4") or
        std.mem.eql(u8, name, "dns6") or std.mem.eql(u8, name, "dnsaddr") or
        std.mem.eql(u8, name, "p2p") or std.mem.eql(u8, name, "unix");
}

fn parseProtocol(name: []const u8, value: ?[]const u8) (Error || std.mem.Allocator.Error)!Protocol {
    if (std.mem.eql(u8, name, "ip4")) return .{ .Ip4 = std.Io.net.Ip4Address.parse(value.?, 0) catch return error.InvalidAddress };
    if (std.mem.eql(u8, name, "ip6")) return .{ .Ip6 = std.Io.net.Ip6Address.parse(value.?, 0) catch return error.InvalidAddress };
    if (std.mem.eql(u8, name, "tcp")) return .{ .Tcp = std.fmt.parseInt(u16, value.?, 10) catch return error.InvalidAddress };
    if (std.mem.eql(u8, name, "udp")) return .{ .Udp = std.fmt.parseInt(u16, value.?, 10) catch return error.InvalidAddress };
    if (std.mem.eql(u8, name, "dns")) return .{ .Dns = value.? };
    if (std.mem.eql(u8, name, "dns4")) return .{ .Dns4 = value.? };
    if (std.mem.eql(u8, name, "dns6")) return .{ .Dns6 = value.? };
    if (std.mem.eql(u8, name, "dnsaddr")) return .{ .Dnsaddr = value.? };
    if (std.mem.eql(u8, name, "p2p")) return .{ .P2P = PeerId.fromString(std.heap.page_allocator, value.?) catch return error.InvalidPeerId };
    if (std.mem.eql(u8, name, "quic")) return .Quic;
    if (std.mem.eql(u8, name, "quic-v1")) return .QuicV1;
    if (std.mem.eql(u8, name, "p2p-circuit")) return .P2pCircuit;
    if (std.mem.eql(u8, name, "webtransport")) return .WebTransport;
    if (std.mem.eql(u8, name, "tls")) return .Tls;
    if (std.mem.eql(u8, name, "ws")) return .Ws;
    if (std.mem.eql(u8, name, "wss")) return .Wss;
    if (std.mem.eql(u8, name, "http")) return .Http;
    if (std.mem.eql(u8, name, "https")) return .Https;
    return .{ .Other = .{ .name = name, .value = value } };
}

fn appendValue(list: *std.ArrayList(u8), allocator: std.mem.Allocator, value: []const u8) std.mem.Allocator.Error!void {
    try list.append(allocator, '/');
    try list.appendSlice(allocator, value);
}

fn appendPort(list: *std.ArrayList(u8), allocator: std.mem.Allocator, port: u16) std.mem.Allocator.Error!void {
    const text = try std.fmt.allocPrint(allocator, "{d}", .{port});
    defer allocator.free(text);
    try appendValue(list, allocator, text);
}

fn appendIp4(list: *std.ArrayList(u8), allocator: std.mem.Allocator, ip: [4]u8) std.mem.Allocator.Error!void {
    const text = try std.fmt.allocPrint(allocator, "{d}.{d}.{d}.{d}", .{ ip[0], ip[1], ip[2], ip[3] });
    defer allocator.free(text);
    try appendValue(list, allocator, text);
}

fn appendIp6(list: *std.ArrayList(u8), allocator: std.mem.Allocator, ip: [16]u8) std.mem.Allocator.Error!void {
    const text = try std.fmt.allocPrint(allocator, "{x}:{x}:{x}:{x}:{x}:{x}:{x}:{x}", .{
        std.mem.readInt(u16, ip[0..2], .big),
        std.mem.readInt(u16, ip[2..4], .big),
        std.mem.readInt(u16, ip[4..6], .big),
        std.mem.readInt(u16, ip[6..8], .big),
        std.mem.readInt(u16, ip[8..10], .big),
        std.mem.readInt(u16, ip[10..12], .big),
        std.mem.readInt(u16, ip[12..14], .big),
        std.mem.readInt(u16, ip[14..16], .big),
    });
    defer allocator.free(text);
    try appendValue(list, allocator, text);
}

test "multiaddr parses and renders WT QUIC addresses" {
    const allocator = std.testing.allocator;
    var addr = try Multiaddr.fromString(allocator, "/ip4/203.0.113.1/udp/4001/quic-v1");
    defer addr.deinit();
    const text = try addr.toString(allocator);
    defer allocator.free(text);
    try std.testing.expectEqualStrings("/ip4/203.0.113.1/udp/4001/quic-v1", text);
}
