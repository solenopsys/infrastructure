const std = @import("std");
const dtls = @import("dtls.zig");
const Sdp = @import("sdp.zig");
const Srtp = @import("srtp/srtp.zig").Session;
const Association = @import("sctp/association.zig");
const Reports = @import("../media/rtcp.zig");
const Ip = std.Io.net.IpAddress;
const Tx = @import("stun/stun.zig").TransportMessage;
pub const Server = @import("ice/agent.zig").Server;
pub const Packet = @import("../media/rtp.zig");
const Peer = @This();
pub const Config = struct {
    allocator: std.mem.Allocator,
    identity: dtls.Identity,
    random: std.Random,
    local: Ip,
    servers: []const Server = &.{},
};
pub const Input = struct { from: Ip, data: []u8 };

allocator: std.mem.Allocator,
local: Ip,
provider: bool,
agent: Sdp.Agent,
tls: dtls.Session,
sdp: Sdp,
ssrc: u32,
rx: ?Srtp = null,
tx: ?Srtp = null,
assoc: ?Association = null,
stream: ?u16 = null,
open: bool = false,
reports: Reports = .{},
ready: bool = false,
negotiated: bool = false,
announced: bool = false,

pub fn create(cfg: Config, offer: ?[]const u8, now: i64) !*Peer {
    const self = try cfg.allocator.create(Peer);
    errdefer cfg.allocator.destroy(self);
    var credentials: [32]u8 = undefined;
    for (&credentials) |*ch| ch.* = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"[cfg.random.int(u6)];
    self.* = .{ .allocator = cfg.allocator, .local = cfg.local, .provider = offer == null, .ssrc = cfg.random.int(u32), .tls = try dtls.Session.init(cfg.random, cfg.identity), .agent = undefined, .sdp = .{ .application = offer == null } };
    errdefer self.tls.deinit();
    self.agent = try .init(cfg.allocator, .{ .credentials = .{ .username = credentials[0..8], .password = credentials[8..] }, .role = .controlling, .random = cfg.random });
    errdefer self.agent.deinit();
    if (offer) |text| {
        try self.sdp.apply(&self.agent, &self.tls, text, true, now);
        self.negotiated = true;
    }
    try self.agent.addLocalAddrs(&.{cfg.local}, now);
    for (cfg.servers) |server| try self.agent.addServer(cfg.local, server, now);
    try self.agent.addLocalAddrs(&.{}, now);
    return self;
}
pub fn destroy(self: *Peer) void {
    if (self.assoc) |*a| a.deinit();
    if (self.rx) |*s| s.deinit(self.allocator);
    if (self.tx) |*s| s.deinit(self.allocator);
    self.tls.deinit();
    self.agent.deinit();
    self.allocator.destroy(self);
}
pub fn answer(self: *Peer, text: []const u8, now: i64) !void {
    if (!self.provider or !self.announced or self.negotiated) return error.UnexpectedAnswer;
    try self.sdp.apply(&self.agent, &self.tls, text, false, now);
    self.negotiated = true;
}

fn sync(self: *Peer, now: i64) !void {
    while (self.agent.pollEvent()) |_| {}
    const connected = switch (self.agent.connection_state) {
        .failed, .closed => return error.ConnectionFailed,
        .connected, .completed => self.negotiated and self.agent.nominated_pair != null,
        else => false,
    };
    if (connected) self.tls.handleTimeout(now);
    while (self.tls.pollEvent()) |ev| switch (ev) {
        .srtp_keying_material => |k| {
            self.rx = Srtp.init(&k.remote_keying_material);
            self.tx = Srtp.init(&k.local_keying_material);
        },
        .connection_state => |state| if (state == .failed or state == .closed) return error.ConnectionFailed,
    };
    self.ready = connected and self.tls.connection_state == .connected and self.tx != null;
    if (self.ready and self.sdp.application and self.assoc == null) {
        self.assoc = Association.init(self.allocator, .{ .source_port = 5000, .dest_port = self.sdp.remote_port, .random = self.tls.random, .supported_extensions = .{ .stream_reconfiguration = true, .partial_reliability = true, .message_interleaving = true } });
        try self.assoc.?.connect();
    }
}

fn events(self: *Peer, a: *Association) !void {
    while (a.pollEvent()) |ev| switch (ev) {
        .comm_down => return error.ChannelClosed,
        .incoming_stream_reset => |id| if (self.provider and (id == null or id == self.stream)) return error.ChannelClosed,
        .comm_up => if (self.provider) {
            const id: u16 = @intFromBool(self.sdp.server);
            self.stream = id;
            // DCEP OPEN, reliable ordered, normal priority, empty protocol.
            try a.handleWrite("\x03\x00\x01\x00\x00\x00\x00\x00\x00\x0a\x00\x00oai-events", .{ .ppid = 50, .stream_id = id });
        },
        else => {},
    };
}
fn receiveData(self: *Peer, data: []const u8, now: i64, sink: anytype) !void {
    const a = if (self.assoc) |*assoc| assoc else return;
    const messages = try a.handleRead(data, now);
    try self.events(a);
    var it = messages orelse return;
    while (it.next()) |msg| {
        if (!self.provider) {
            // Browser channels never feed the provider control path.
            if (msg.ppid == 50 and msg.data.len >= 12 and msg.data[0] == 3 and self.stream == null) {
                self.stream = msg.stream_id;
                try a.handleWrite("\x02", .{ .ppid = 50, .stream_id = msg.stream_id });
            }
            continue;
        }
        if (msg.stream_id != self.stream) continue;
        if (msg.ppid == 50 and std.mem.eql(u8, msg.data, "\x02")) self.open = true;
        if (self.open and msg.ppid == 51 and msg.data.len <= 65536) try sink.event(msg.data);
    }
}
pub fn read(self: *Peer, input: Input, now: i64, sink: anytype) !void {
    const result = try self.agent.handleRead(.{ .data = input.data, .from = &input.from, .to = &self.local }, now);
    try self.sync(now);
    const data = switch (result) {
        .consumed => return,
        .app_data => |d| d,
    };
    if (self.agent.nominated_pair == null or !self.negotiated or data.len < 2) return;
    var plain: [2048]u8 = undefined;
    if (data[0] >= 20 and data[0] <= 63) {
        const event = try self.tls.handleRead(data, now, &plain);
        try self.sync(now);
        switch (event) {
            .consumed => {},
            .app_data => |bytes| try self.receiveData(bytes, now, sink),
        }
    } else if (data[0] >> 6 == 2 and self.ready) {
        if (data[1] >= 192 and data[1] <= 223) {
            self.reports.read(try self.rx.?.decryptRtcp(self.allocator, data, &plain), now);
        } else if (self.sdp.direction != .inactive and self.sdp.direction != .sendonly) {
            const packet = try Packet.parse(try self.rx.?.decryptRtp(self.allocator, data, &plain));
            if (packet.header.payload_type != self.sdp.pt) return;
            self.reports.received(packet.header, now);
            try sink.audio(packet);
        }
    }
}
pub fn canTalk(self: *const Peer) bool {
    return self.ready and (!self.provider or self.open);
}
pub fn sendText(self: *Peer, data: []const u8, _: i64) !void {
    if (!self.provider or !self.canTalk()) return error.NoChannel;
    if (data.len == 0) return error.EmptyEvent;
    if (data.len > self.sdp.remote_limit) return error.MessageTooLarge;
    try self.assoc.?.handleWrite(data, .{ .ppid = 51, .stream_id = self.stream.? });
}

// Leave room for a TURN Send indication or ChannelData and alignment.
fn payload(self: *Peer, buf: []u8) ![]u8 {
    const offset, _ = self.agent.getDataFrameSize(0);
    if (buf.len < offset + 3) return error.WriteFailed;
    return buf[offset .. buf.len - 3];
}
pub fn canSendAudio(self: *const Peer) bool {
    return self.ready and (self.sdp.direction == .sendrecv or self.sdp.direction == .sendonly);
}
pub fn sendRtp(self: *Peer, p: *const Packet, buf: []u8, wall_us: i64) !Tx {
    if (!self.canSendAudio()) return error.AudioDisabled;
    var packet = p.*;
    packet.header.ssrc = self.ssrc;
    packet.header.payload_type = self.sdp.pt;
    var plain: [1500]u8 = undefined;
    var w = std.Io.Writer.fixed(&plain);
    try packet.write(&w);
    const bytes = try self.tx.?.encryptRtp(self.allocator, w.buffered(), try self.payload(buf));
    const tx = try self.agent.handleWrite(buf, bytes.len);
    self.reports.sent(packet, wall_us);
    return tx;
}
fn flush(self: *Peer, buf: []u8, n: usize, sink: anytype) !void {
    const msg = try self.agent.handleWrite(buf, n);
    try sink.datagram(msg.to.*, msg.data);
}
fn drainTls(self: *Peer, buf: []u8, sink: anytype) !void {
    if (self.agent.nominated_pair == null) return;
    const out = try self.payload(buf);
    for (0..32) |_| {
        const bytes = (try self.tls.pollTransmit(out)) orelse break;
        try self.flush(buf, bytes.len, sink);
    }
}
pub fn pump(self: *Peer, now: i64, wall_us: i64, sink: anytype) !void {
    if (self.agent.pollTimeout()) |due| if (now >= due) try self.agent.handleTimeout(now);
    try self.sync(now);
    if (self.agent.gathering_state == .complete and !self.announced) {
        var w = std.Io.Writer.Allocating.init(self.allocator);
        defer w.deinit();
        var fp: [32]u8 = undefined;
        self.tls.getFingerprint(&fp);
        try self.sdp.write(&w.writer, &self.agent, fp, self.ssrc, self.provider);
        try sink.description(w.written());
        self.announced = true;
    }
    var buf: [2048]u8 = undefined;
    for (0..32) |_| {
        const msg = (try self.agent.pollTransmit(&buf)) orelse break;
        try sink.datagram(msg.to.*, msg.data);
    }
    try self.drainTls(&buf, sink);
    if (!self.ready) return;
    const out = try self.payload(&buf);
    if (self.assoc) |*a| {
        if (a.pollTimeout()) |due| if (now >= due) try a.handleTimeout(now);
        try self.events(a);
        var block: [1200]u8 = undefined;
        for (0..32) |_| {
            const data = (try a.pollTransmit(&block, now)) orelse break;
            try self.flush(&buf, try self.tls.handleWrite(data, out), sink);
        }
    }
    if (now >= self.reports.next) {
        var plain: [80]u8 = undefined;
        const data = try self.reports.write(&plain, self.ssrc, now, wall_us);
        const encrypted = try self.tx.?.encryptRtcp(self.allocator, data, out);
        try self.flush(&buf, encrypted.len, sink);
    }
}
pub fn shutdown(self: *Peer, _: i64, sink: anytype) void {
    self.tls.close();
    var buf: [2048]u8 = undefined;
    self.drainTls(&buf, sink) catch {};
}
