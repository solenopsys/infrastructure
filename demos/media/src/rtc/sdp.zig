// Single bundled Opus stream and an optional SCTP section. Keep only values
// that outlive the signaling packet. The ICE agent copies the credentials.
const std = @import("std");
const mem = std.mem;
const ice = @import("ice/ice.zig");
pub const Agent = @import("ice/agent.zig").Agent(.{});
const Sdp = @This();
const Setup = enum { active, passive, actpass };
const Direction = enum { sendrecv, sendonly, recvonly, inactive };
const Mid = struct {
    bytes: [32]u8 = @splat(0),
    len: usize = 0,
    fn set(mid: *Mid, v: []const u8) !void {
        if (v.len == 0 or v.len > mid.bytes.len or mem.indexOfAny(u8, v, " \t\r\n") != null) return error.InvalidMid;
        @memcpy(mid.bytes[0..v.len], v);
        mid.len = v.len;
    }
    fn get(mid: *const Mid, default: []const u8) []const u8 {
        return if (mid.len == 0) default else mid.bytes[0..mid.len];
    }
};
pt: u7 = 111,
audio: Mid = .{},
data: Mid = .{},
application: bool = false,
remote_port: u16 = 0,
server: bool = false,
direction: Direction = .sendrecv,
remote_limit: usize = 65536,

pub fn apply(self: *Sdp, agent: *Agent, session: anytype, text: []const u8, offer: bool, now: i64) !void {
    var lines = mem.splitScalar(u8, text, '\n');
    var section: enum { session, audio, data } = .session;
    var setup: ?Setup = null;
    var pin: ?[32]u8 = null;
    var user: []const u8 = "";
    var pwd: []const u8 = "";
    var formats: []const u8 = "";
    var opus: ?u7 = null;
    var mux = false;
    var lite = false;
    var channel = false;
    var candidates: [16]ice.Candidate = undefined;
    var count: usize = 0;
    while (lines.next()) |raw| {
        const line = mem.trim(u8, raw, " \r\t");
        if (mem.startsWith(u8, line, "m=")) {
            var fields = mem.tokenizeScalar(u8, line[2..], ' ');
            const kind = fields.next() orelse return error.InvalidMedia;
            const port = try std.fmt.parseInt(u16, fields.next() orelse return error.InvalidMedia, 10);
            const proto = fields.next() orelse return error.InvalidMedia;
            if (mem.eql(u8, kind, "audio") and section == .session and port != 0 and mem.eql(u8, proto, "UDP/TLS/RTP/SAVPF")) {
                formats = fields.rest();
                section = .audio;
            } else if (mem.eql(u8, kind, "application") and section == .audio and mem.eql(u8, proto, "UDP/DTLS/SCTP")) {
                if (!mem.eql(u8, fields.next() orelse "", "webrtc-datachannel")) return error.UnsupportedMedia;
                if (port == 0 and !offer) return error.MissingChannel;
                section = .data;
                channel = true;
            } else return error.UnsupportedMedia;
            continue;
        }
        if (!mem.startsWith(u8, line, "a=")) continue;
        const attr = line[2..];
        if (mem.eql(u8, attr, "ice-lite")) lite = true;
        if (mem.eql(u8, attr, "rtcp-mux") and section == .audio) mux = true;
        const colon = mem.indexOfScalar(u8, attr, ':') orelse {
            if (section != .data) if (std.meta.stringToEnum(Direction, attr)) |dir| {
                self.direction = switch (dir) {
                    .sendonly => .recvonly,
                    .recvonly => .sendonly,
                    else => dir,
                };
            };
            continue;
        };
        const name = attr[0..colon];
        const value = attr[colon + 1 ..];
        if (mem.eql(u8, name, "mid")) {
            if (section == .audio) try self.audio.set(value) else if (section == .data) try self.data.set(value);
        } else if (mem.eql(u8, name, "rtpmap") and section == .audio) {
            var tokens = mem.tokenizeScalar(u8, value, ' ');
            const num = tokens.next() orelse continue;
            if (!std.ascii.eqlIgnoreCase(tokens.next() orelse "", "opus/48000/2")) continue;
            var pts = mem.tokenizeScalar(u8, formats, ' ');
            while (pts.next()) |pt| if (mem.eql(u8, pt, num)) {
                opus = try std.fmt.parseInt(u7, pt, 10);
                break;
            };
        } else if (mem.eql(u8, name, "fingerprint")) {
            if (!std.ascii.startsWithIgnoreCase(value, "sha-256 ")) continue;
            var hash: [32]u8 = undefined;
            var octets = mem.splitScalar(u8, value[8..], ':');
            for (&hash) |*byte| {
                const pair = octets.next() orelse return error.InvalidFingerprint;
                if (pair.len != 2) return error.InvalidFingerprint;
                byte.* = try std.fmt.parseInt(u8, pair, 16);
            }
            if (octets.next() != null) return error.InvalidFingerprint;
            if (pin) |known| if (!mem.eql(u8, &known, &hash)) return error.ConflictingFingerprint;
            pin = hash;
        } else if (mem.eql(u8, name, "candidate")) {
            if (count == candidates.len) continue;
            const candidate = ice.Candidate.parse(value) catch continue;
            if (candidate.component != 1 or candidate.transport != .udp or candidate.address != .ip4) continue;
            for (candidates[0..count]) |*prev| {
                if (prev.address.eql(&candidate.address)) break;
            } else {
                candidates[count] = candidate;
                count += 1;
            }
        } else if (mem.eql(u8, name, "ice-ufrag")) {
            if (user.len > 0 and !mem.eql(u8, user, value)) return error.Unbundled;
            user = value;
        } else if (mem.eql(u8, name, "ice-pwd")) {
            if (pwd.len > 0 and !mem.eql(u8, pwd, value)) return error.Unbundled;
            pwd = value;
        } else if (mem.eql(u8, name, "setup")) {
            const role = std.meta.stringToEnum(Setup, value) orelse return error.InvalidSetup;
            if (setup != null and setup.? != role) return error.Unbundled;
            setup = role;
        } else if (section == .data and mem.eql(u8, name, "sctp-port")) {
            self.remote_port = try std.fmt.parseInt(u16, value, 10);
        } else if (section == .data and mem.eql(u8, name, "max-message-size")) {
            const limit = try std.fmt.parseInt(u32, value, 10);
            if (limit != 0) self.remote_limit = @min(limit, self.remote_limit);
        }
    }
    if (!mux or opus == null or opus.? < 96 or setup == null or pin == null or user.len == 0 or pwd.len == 0) return error.IncompleteSdp;
    if (!offer and (!channel or setup == .actpass or opus.? != 111)) return error.InvalidAnswer;
    if (channel and self.remote_port == 0) return error.MissingChannel;
    if (channel and mem.eql(u8, self.audio.get("0"), self.data.get("1"))) return error.InvalidMid;
    self.pt = opus.?;
    self.application = channel;
    self.server = setup == .active;
    session.setPeerFingerprint(&pin.?);
    try session.setRole(self.server);
    agent.role = if (!offer or lite) .controlling else .controlled;
    try agent.setRemoteCredentials(.{ .username = user, .password = pwd }, now);
    for (candidates[0..count]) |candidate| try agent.addRemoteCandidate(candidate, now);
}
pub fn write(self: *const Sdp, w: *std.Io.Writer, agent: *const Agent, fingerprint: [32]u8, ssrc: u32, offer: bool) !void {
    const audio = self.audio.get("0");
    const data = self.data.get("1");
    try w.print("v=0\r\no=- {d} 1 IN IP4 0.0.0.0\r\ns=-\r\nt=0 0\r\na=group:BUNDLE {s}", .{ ssrc, audio });
    if (self.application) try w.print(" {s}", .{data});
    try w.writeAll("\r\na=msid-semantic: WMS resonus\r\n");
    try w.print("m=audio 9 UDP/TLS/RTP/SAVPF {d}\r\nc=IN IP4 0.0.0.0\r\na=mid:{s}\r\na={s}\r\na=rtcp-mux\r\n", .{ self.pt, audio, @tagName(self.direction) });
    try w.print("a=rtpmap:{d} opus/48000/2\r\na=fmtp:{d} minptime=10;useinbandfec=1\r\na=ptime:20\r\n", .{ self.pt, self.pt });
    if (self.direction == .sendrecv or self.direction == .sendonly) try w.print("a=msid:resonus audio\r\na=ssrc:{d} cname:resonus\r\na=ssrc:{d} msid:resonus audio\r\n", .{ ssrc, ssrc });
    try self.transport(w, agent, fingerprint, offer);
    for (agent.candidates[0..agent.candidates_len]) |candidate| try w.print("a=candidate:{f}\r\n", .{candidate});
    try w.writeAll("a=end-of-candidates\r\n");
    if (self.application) {
        try w.print("m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\nc=IN IP4 0.0.0.0\r\na=mid:{s}\r\na=sctp-port:5000\r\na=max-message-size:65536\r\n", .{data});
        try self.transport(w, agent, fingerprint, offer);
    }
}
fn transport(self: *const Sdp, w: *std.Io.Writer, agent: *const Agent, fp: [32]u8, offer: bool) !void {
    const creds = agent.getLocalCredentials();
    try w.print("a=ice-ufrag:{s}\r\na=ice-pwd:{s}\r\na=setup:{s}\r\na=fingerprint:sha-256 ", .{ creds.username, creds.password, if (offer) "actpass" else if (self.server) "passive" else "active" });
    for (fp, 0..) |byte, i| {
        if (i != 0) try w.writeByte(':');
        try w.print("{X:0>2}", .{byte});
    }
    try w.writeAll("\r\n");
}
