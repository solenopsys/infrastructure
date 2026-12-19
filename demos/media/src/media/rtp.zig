// The SIP and WebRTC paths share a single packet representation. Consume
// CSRCs/extensions/padding on input; generate a fresh base header on output.
const std = @import("std");
const Packet = @This();
pub const ParseError = error{MalformedPacket};
pub const Header = struct {
    version: u2 = 2,
    marker: bool,
    payload_type: u7,
    sequence_number: u16,
    timestamp: u32,
    ssrc: u32,
};
header: Header,
payload: []const u8,

pub fn getHeaderSize(b: []const u8) ParseError!usize {
    if (b.len < 12 or b[0] >> 6 != 2) return error.MalformedPacket;
    var n: usize = 12 + 4 * (b[0] & 15);
    if (b[0] & 16 != 0) {
        if (b.len < n + 4) return error.MalformedPacket;
        n += 4 + 4 * @as(usize, std.mem.readInt(u16, b[n + 2 ..][0..2], .big));
    }
    if (n > b.len) return error.MalformedPacket;
    return n;
}
pub fn parse(b: []const u8) ParseError!Packet {
    const n = try getHeaderSize(b);
    const padded = b[0] & 32 != 0;
    const padding = if (padded) b[b.len - 1] else 0;
    if ((padded and padding == 0) or padding > b.len - n) return error.MalformedPacket;
    return .{ .header = .{
        .marker = b[1] & 128 != 0,
        .payload_type = @truncate(b[1]),
        .sequence_number = std.mem.readInt(u16, b[2..4], .big),
        .timestamp = std.mem.readInt(u32, b[4..8], .big),
        .ssrc = std.mem.readInt(u32, b[8..12], .big),
    }, .payload = b[n .. b.len - padding] };
}
pub fn write(p: Packet, w: *std.Io.Writer) !void {
    try w.writeByte(0x80);
    try w.writeByte(@as(u8, p.header.payload_type) | (@as(u8, @intFromBool(p.header.marker)) << 7));
    try w.writeInt(u16, p.header.sequence_number, .big);
    try w.writeInt(u32, p.header.timestamp, .big);
    try w.writeInt(u32, p.header.ssrc, .big);
    try w.writeAll(p.payload);
}
