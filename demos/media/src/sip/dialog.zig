// One UDP dialog. The owner supplies monotonic deadlines and retains no RX buffers.
const std = @import("std");
const mem = std.mem;
const Ip = std.Io.net.IpAddress;
const msg = @import("message.zig");
pub const Message = msg.SipMsg;
pub const digest = @import("digest.zig");
pub const Dialog = @This();
pub const Trunk = struct { address: Ip, uri: []const u8, auth: ?digest.AuthCreds = null };
pub const Route = struct {
    source: Ip,
    number: []const u8,
    scope: []const u8,
    trunk: ?Trunk = null,
    ai: bool = true,
    instructions: []const u8 = "",
};
pub const State = enum { pending, ringing, awaiting_ack, established, ended };
pub const Local = struct { ip: []const u8, port: u16, media_port: u16 };
pub const Audio = struct {
    remote: Ip,
    pt: u7,
    pub fn negotiate(m: *const Message) !Audio {
        var it = mem.splitSequence(u8, m.body, "\r\n");
        var address: []const u8 = "";
        var formats: []const u8 = "";
        var port: u16 = 0;
        var active = false;
        var seen = false;
        var pt: ?u7 = null;
        while (it.next()) |line| {
            if (mem.startsWith(u8, line, "m=")) {
                if (active) break;
                seen = true;
                if (!mem.startsWith(u8, line, "m=audio ")) continue;
                active = true;
                var fields = mem.tokenizeScalar(u8, line[8..], ' ');
                port = try std.fmt.parseInt(u16, fields.next() orelse return error.InvalidPort, 10);
                if (!eq(fields.next() orelse "", "RTP/AVP")) return error.UnsupportedTransport;
                formats = fields.rest();
            } else if ((!seen or active) and mem.startsWith(u8, line, "c=IN IP4 ")) {
                address = line[9..];
            } else if (active and mem.startsWith(u8, line, "a=rtpmap:")) {
                var fields = mem.tokenizeScalar(u8, line[9..], ' ');
                const id = fields.next() orelse continue;
                if (!std.ascii.eqlIgnoreCase(fields.next() orelse "", "opus/48000/2")) continue;
                var ids = mem.tokenizeScalar(u8, formats, ' ');
                while (ids.next()) |f| if (eq(f, id)) {
                    pt = try std.fmt.parseInt(u7, id, 10);
                    break;
                };
            } else if (active and mem.startsWith(u8, line, "a=ptime:") and !eq(line, "a=ptime:20")) return error.UnsupportedPtime;
        }
        if (port == 0 or pt == null or pt.? < 96) return error.NoOpus;
        return .{ .remote = try Ip.parseIp4(address, port), .pt = pt.? };
    }
};
pub fn eq(a: []const u8, b: []const u8) bool {
    return mem.eql(u8, a, b);
}
pub fn parse(raw: []const u8) !Message {
    if (raw.len > 8192 or mem.indexOf(u8, raw, "\r\n\r\n") == null) return error.BadSip;
    const m = try Message.parse(raw);
    for ([_][]const u8{ "via", "from", "to", "call-id", "cseq" }) |key| {
        const v = m.getHeader(key);
        if (v.len == 0 or mem.indexOfAny(u8, v, "\r\n\x00") != null) return error.BadSip;
    }
    for (m.header_values[0..m.header_count]) |v| if (mem.indexOfAny(u8, v, "\r\n\x00") != null) return error.BadSip;
    var sequence = mem.tokenizeAny(u8, m.getHeader("cseq"), " \t");
    _ = try std.fmt.parseInt(u31, sequence.next() orelse return error.BadSip, 10);
    const method = sequence.next() orelse return error.BadSip;
    if (!m.isResponse() and !eq(method, m.method)) return error.BadSip;
    const len = m.getHeader("content-length");
    if (len.len > 0 and try std.fmt.parseInt(usize, len, 10) != m.body.len) return error.BadLength;
    return m;
}
pub fn number(m: *const Message) []const u8 {
    return msg.extractPhone(m.getHeader("to"));
}
fn uri(header: []const u8) ![]const u8 {
    const start = mem.indexOf(u8, header, "sip:") orelse return error.MissingUri;
    const rest = header[start..];
    return rest[0 .. mem.indexOfAny(u8, rest, "> \r\n") orelse rest.len];
}
fn sdp(out: []u8, local: Local, id: u64, pt: u7) ![]const u8 {
    return std.fmt.bufPrint(out, "v=0\r\no=- {d} 1 IN IP4 {s}\r\ns=Revolution\r\nc=IN IP4 {s}\r\nt=0 0\r\n" ++
        "m=audio {d} RTP/AVP {d}\r\na=rtpmap:{d} opus/48000/2\r\na=fmtp:{d} minptime=10;useinbandfec=1\r\na=ptime:20\r\na=sendrecv\r\n", .{ id, local.ip, local.ip, local.media_port, pt, pt, pt });
}
pub fn response(buf: []u8, m: *const Message, status: []const u8, tag: u64, local: Local, body: []const u8) ![]const u8 {
    var w = std.Io.Writer.fixed(buf);
    try w.print("SIP/2.0 {s}\r\n", .{status});
    for (m.header_names[0..m.header_count], m.header_values[0..m.header_count]) |k, v| {
        if (std.ascii.eqlIgnoreCase(k, "via")) try w.print("Via: {s}\r\n", .{v});
    }
    const to = m.getHeader("to");
    try w.print("From: {s}\r\nTo: {s}", .{ m.getHeader("from"), to });
    if (mem.indexOf(u8, to, ";tag=") == null and !mem.startsWith(u8, status, "100")) try w.print(";tag={x}", .{tag});
    try w.print("\r\nCall-ID: {s}\r\nCSeq: {s}\r\nContact: <sip:gateway@{s}:{d}>\r\n", .{ m.getHeader("call-id"), m.getHeader("cseq"), local.ip, local.port });
    if (body.len > 0) try w.writeAll("Content-Type: application/sdp\r\n");
    try w.print("Content-Length: {d}\r\n\r\n{s}", .{ body.len, body });
    return w.buffered();
}

peer: Ip,
local: Local,
audio: ?Audio = null,
state: State = .pending,
id: []const u8,
tag: u64,
from: []const u8,
to: []const u8,
target: []const u8,
original: []const u8 = "",
invite_uri: []const u8 = "",
cseq: u32 = 1,
branch: u64,
retry_at: ?i64 = null,
delay: i64 = 500,
cached: [8192]u8 = undefined,
len: usize = 0,

pub fn inbound(a: mem.Allocator, raw: []const u8, peer: Ip, local: Local, tag: u64) !Dialog {
    const copy = try a.dupe(u8, raw);
    const m = try parse(copy);
    return .{ .peer = peer, .local = local, .original = copy, .id = m.getHeader("call-id"), .audio = try Audio.negotiate(&m), .tag = tag, .branch = tag, .from = try std.fmt.allocPrint(a, "{s};tag={x}", .{ m.getHeader("to"), tag }), .to = m.getHeader("from"), .target = uri(m.getHeader("contact")) catch try uri(m.getHeader("from")) };
}
pub fn outbound(a: mem.Allocator, trunk: Trunk, local: Local, tag: u64) !Dialog {
    if (!mem.startsWith(u8, trunk.uri, "sip:") or mem.indexOfAny(u8, trunk.uri, "\r\n") != null) return error.BadTarget;
    return .{ .peer = trunk.address, .local = local, .id = try std.fmt.allocPrint(a, "{x}@{s}", .{ tag, local.ip }), .tag = tag, .branch = tag, .from = try std.fmt.allocPrint(a, "<sip:gateway@{s}:{d}>;tag={x}", .{ local.ip, local.port, tag }), .to = try std.fmt.allocPrint(a, "<{s}>", .{trunk.uri}), .target = trunk.uri, .invite_uri = trunk.uri };
}
pub fn matches(d: *const Dialog, m: *const Message, remote: Ip) bool {
    return d.peer.eql(&remote) and eq(d.id, m.getHeader("call-id"));
}
pub fn accept(d: *Dialog, now: i64) !void {
    const m = try parse(d.original);
    var body: [512]u8 = undefined;
    d.len = (try response(&d.cached, &m, "200 OK", d.tag, d.local, try sdp(&body, d.local, d.tag, d.audio.?.pt))).len;
    d.state = .awaiting_ack;
    d.retry_at = now + 500;
    d.delay = 500;
}
pub fn invite(d: *Dialog, now: i64, auth: []const u8) !void {
    var body: [512]u8 = undefined;
    d.len = (try d.request(&d.cached, "INVITE", d.to, try sdp(&body, d.local, d.tag, 111), auth)).len;
    d.retry_at = now + 500;
    d.delay = 500;
    d.state = .pending;
}
pub fn due(d: *Dialog, now: i64) bool {
    if (now < (d.retry_at orelse return false)) return false;
    d.delay = @min(4000, d.delay * 2);
    d.retry_at = now + d.delay;
    return true;
}
pub fn request(d: *const Dialog, buf: []u8, method: []const u8, to: []const u8, body: []const u8, auth: []const u8) ![]const u8 {
    var w = std.Io.Writer.fixed(buf);
    const bye = eq(method, "BYE");
    const fresh = bye or (eq(method, "ACK") and d.state == .established);
    const target = if (eq(method, "CANCEL")) d.invite_uri else d.target;
    try w.print("{s} {s} SIP/2.0\r\nVia: SIP/2.0/UDP {s}:{d};branch=z9hG4bK{x};rport\r\nMax-Forwards: 70\r\n", .{ method, target, d.local.ip, d.local.port, d.branch +% @as(u64, if (bye) 3 else if (fresh) 2 else 0) });
    try w.print("From: {s}\r\nTo: {s}\r\nCall-ID: {s}\r\nCSeq: {d} {s}\r\nContact: <sip:gateway@{s}:{d}>\r\n", .{ d.from, to, d.id, d.cseq +% @as(u32, @intFromBool(bye)), method, d.local.ip, d.local.port });
    if (auth.len != 0) try w.print("{s}\r\n", .{auth});
    if (body.len != 0) try w.writeAll("Content-Type: application/sdp\r\n");
    try w.print("Content-Length: {d}\r\n\r\n{s}", .{ body.len, body });
    return w.buffered();
}
pub fn answered(d: *Dialog, a: mem.Allocator, m: *const Message) !void {
    d.to = try a.dupe(u8, m.getHeader("to"));
    if (uri(m.getHeader("contact"))) |contact| d.target = try a.dupe(u8, contact) else |_| {}
    d.state = .established;
    d.retry_at = null;
}

pub fn sameInvite(d: *const Dialog, request_msg: *const Message) !bool {
    const original = try parse(d.original);
    var a = mem.tokenizeAny(u8, original.getHeader("cseq"), " \t");
    var b = mem.tokenizeAny(u8, request_msg.getHeader("cseq"), " \t");
    return eq(a.next() orelse return false, b.next() orelse return false) and eq(original.getHeader("from"), request_msg.getHeader("from"));
}
