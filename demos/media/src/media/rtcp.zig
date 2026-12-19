// Compound RTCP for one Opus SSRC per direction (48 kHz).
const std = @import("std");
const Packet = @import("rtp.zig");
const Reports = @This();
next: i64 = 0,
packets: u32 = 0,
octets: u32 = 0,
timestamp: u32 = 0,
sent_us: ?i64 = null,
rx: ?Receiver = null,

const Receiver = struct {
    ssrc: u32,
    base: u32,
    highest: u32,
    count: u32 = 0,
    expected_prior: u32 = 0,
    received_prior: u32 = 0,
    transit: u32,
    jitter16: u64 = 0,
    lsr: u32 = 0,
    sr_ms: ?i64 = null,
};
pub fn sent(r: *Reports, p: Packet, wall: i64) void {
    r.packets +%= 1;
    r.octets +%= @intCast(p.payload.len);
    r.timestamp = p.header.timestamp;
    r.sent_us = wall;
}
pub fn received(r: *Reports, h: Packet.Header, now: i64) void {
    const arrival: u32 = @truncate(@as(u64, @bitCast(now)) *% 48);
    const transit = arrival -% h.timestamp;
    if (r.rx == null or r.rx.?.ssrc != h.ssrc) r.rx = .{ .ssrc = h.ssrc, .base = h.sequence_number, .highest = h.sequence_number, .transit = transit };
    const rx = &r.rx.?;
    const step: i16 = @bitCast(h.sequence_number -% @as(u16, @truncate(rx.highest)));
    if (step > 0) rx.highest +%= @intCast(step);
    rx.count +%= 1;
    const delta: i32 = @bitCast(transit -% rx.transit);
    rx.jitter16 = rx.jitter16 - ((rx.jitter16 + 8) >> 4) + @abs(delta);
    rx.transit = transit;
}
pub fn read(r: *Reports, compound: []const u8, now: i64) void {
    const rx = if (r.rx) |*value| value else return;
    var b = compound;
    while (b.len >= 4 and b[0] >> 6 == 2) {
        const len = 4 * (1 + @as(usize, std.mem.readInt(u16, b[2..4], .big)));
        if (len > b.len) return;
        if (b[1] == 200 and len >= 28 and std.mem.readInt(u32, b[4..8], .big) == rx.ssrc) {
            rx.lsr = std.mem.readInt(u32, b[10..14], .big);
            rx.sr_ms = now;
        }
        b = b[len..];
    }
}
pub fn write(r: *Reports, buf: []u8, ssrc: u32, now: i64, wall: i64) ![]const u8 {
    var w = std.Io.Writer.fixed(buf);
    const sender = r.sent_us != null;
    const block = r.rx != null;
    try w.writeByte(if (block) 0x81 else 0x80);
    try w.writeByte(if (sender) 200 else 201);
    const words: u16 = if (sender) 6 else 1;
    try w.writeInt(u16, if (block) words + 6 else words, .big);
    try w.writeInt(u32, ssrc, .big);
    if (r.sent_us) |last| {
        const us: u64 = @intCast(@max(wall, 0));
        try w.writeInt(u32, @truncate(us / 1000000 + 2208988800), .big);
        try w.writeInt(u32, @intCast(((us % 1000000) << 32) / 1000000), .big);
        const elapsed: u64 = @intCast(@max(wall - last, 0));
        try w.writeInt(u32, r.timestamp +% @as(u32, @truncate(elapsed * 48 / 1000)), .big);
        try w.writeInt(u32, r.packets, .big);
        try w.writeInt(u32, r.octets, .big);
    }
    if (r.rx) |*rx| {
        const expected = rx.highest -% rx.base +% 1;
        const interval = expected -% rx.expected_prior;
        const missing = interval -| (rx.count -% rx.received_prior);
        const fraction = (@as(u64, missing) << 8) / @max(interval, 1);
        try w.writeInt(u32, rx.ssrc, .big);
        try w.writeByte(@intCast(@min(fraction, 255)));
        try w.writeInt(i24, @intCast(std.math.clamp(@as(i64, expected) - rx.count, -8388608, 8388607)), .big);
        try w.writeInt(u32, rx.highest, .big);
        try w.writeInt(u32, @intCast(rx.jitter16 >> 4), .big);
        try w.writeInt(u32, rx.lsr, .big);
        const delay: u64 = if (rx.sr_ms) |t| @intCast(@max(now - t, 0)) else 0;
        try w.writeInt(u32, @truncate(delay * 65536 / 1000), .big);
        rx.expected_prior = expected;
        rx.received_prior = rx.count;
    }
    try w.writeAll("\x81\xca\x00\x04");
    try w.writeInt(u32, ssrc, .big);
    try w.writeAll("\x01\x07resonus\x00\x00\x00");
    r.next = now + 1000;
    return w.buffered();
}
