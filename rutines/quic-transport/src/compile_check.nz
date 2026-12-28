const std = @import("std");
const quic = @import("quic-transport");

const QuicClientHandler = struct {
    pub const protocol: quic.wt_event_loop.Protocol = .quic;
    pub fn onStreamData(_: *@This(), _: *quic.ClientSession, _: u64, _: []const u8, _: bool) void {}
};

const QuicServerHandler = struct {
    pub const protocol: quic.wt_event_loop.Protocol = .webtransport;
    pub const raw_quic = true;
    pub fn onQuicConnected(_: *@This(), _: *quic.Session) void {}
    pub fn onStreamData(_: *@This(), _: *quic.Session, _: u64, _: []const u8, _: bool) void {}
};

comptime {
    _ = quic.Peer(QuicClientHandler);
    _ = quic.Server(QuicServerHandler);
}

pub fn main() void {
    const allocator = std.heap.page_allocator;
    const encoded = quic.Frame.encodeAlloc(allocator, .{ .envelope = "e", .payload = "p" }, .{}) catch unreachable;
    defer allocator.free(encoded);
    _ = quic.Frame.decode(encoded, .{}) catch unreachable;
}
