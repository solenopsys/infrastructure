const std = @import("std");
const mail = @import("mail.zig");
const Peer = @import("../rtc/peer.zig");
const Gateway = @import("../gateway.zig");
const Worker = @This();
const Ip = std.Io.net.IpAddress;
const Session = struct {
    peer: *Peer,
    key: mail.Key,
    instructions: []u8,
    transfer: bool,
    dictation: bool,
    announced: bool = false,
};
sessions: [][4]?Session,
random: std.Random.DefaultCsprng,
allocator: std.mem.Allocator,
identity: ?@import("../rtc/dtls.zig").Identity,
servers: []const Peer.Server,
ip: []const u8,
base: u16,

pub fn init(cfg: Gateway.Config) !Worker {
    var seed: [32]u8 = undefined;
    cfg.random.bytes(&seed);
    defer std.crypto.secureZero(u8, &seed);
    const sessions = try cfg.allocator.alloc([4]?Session, cfg.capacity);
    for (sessions) |*s| s.* = @splat(null);
    return .{ .sessions = sessions, .allocator = cfg.allocator, .identity = cfg.identity, .servers = cfg.ice_servers, .ip = cfg.ip, .base = cfg.first_media_port, .random = .init(seed) };
}
fn close(w: *Worker, slot: *?Session, l: ?*mail.Links, now: i64) void {
    const s = if (slot.*) |*value| value else return;
    if (l) |links| s.peer.shutdown(now, Sink{ .session = s, .links = links, .closing = true });
    s.peer.destroy();
    w.allocator.free(s.instructions);
    slot.* = null;
}
pub fn deinit(w: *Worker) void {
    for (w.sessions) |*row| for (row) |*s| w.close(s, null, 0);
    w.allocator.free(w.sessions);
    std.crypto.secureZero(u8, std.mem.asBytes(&w.random));
    if (w.identity) |*id| std.crypto.secureZero(u8, std.mem.asBytes(id));
}
fn open(w: *Worker, item: *mail.Item, clock: Gateway.Clock) !Session {
    const m = item.msg;
    const k = m.key;
    const port = w.base + @as(u16, @intCast(k.slot)) * Gateway.ports_per_call + k.leg;
    const instructions = try w.allocator.dupe(u8, item.second());
    errdefer w.allocator.free(instructions);
    const p = try Peer.create(.{ .allocator = w.allocator, .identity = w.identity orelse return error.MissingIdentity, .random = w.random.random(), .local = try Ip.parseIp4(w.ip, port), .servers = w.servers }, if (k.leg == 2) item.first() else null, clock.ms);
    return .{ .key = k, .peer = p, .instructions = instructions, .transfer = m.transfer, .dictation = m.dictation };
}
fn apply(w: *Worker, l: *mail.Links, item: *mail.Item, clock: Gateway.Clock) !void {
    const m = item.msg;
    const k = m.key;
    const slot = &w.sessions[k.slot][k.leg - 2];
    if (slot.* != null and slot.*.?.key.id != k.id) w.close(slot, null, 0);
    if (m.tag == .open) {
        if (slot.* != null) return error.DuplicatePeer;
        slot.* = try w.open(item, clock);
        return;
    }
    const s = if (slot.*) |*value| value else return;
    const sink = Sink{ .session = s, .links = l };
    switch (m.tag) {
        .answer => try s.peer.answer(item.first(), clock.ms),
        .command => try s.peer.sendText(item.first(), clock.ms),
        .udp => try s.peer.read(.{ .from = m.remote.?, .data = item.first() }, clock.ms, sink),
        .audio => if (s.peer.canSendAudio()) {
            var buf: [2048]u8 = undefined;
            const packet = Peer.Packet{ .header = m.header.?, .payload = item.first() };
            const tx = try s.peer.sendRtp(&packet, &buf, clock.unix_us);
            try sink.datagram(tx.to.*, tx.data);
        },
        else => unreachable,
    }
}
fn failure(l: *mail.Links, key: mail.Key, err: anyerror) void {
    l.from_rtc.send(.{ .key = key, .tag = .failure, .err = err }, "", "") catch {};
}
pub fn poll(w: *Worker, l: *mail.Links, clock: Gateway.Clock, budget: usize) void {
    for (0..budget) |_| {
        const item = l.to_rtc.peek() orelse break;
        defer l.to_rtc.release();
        const k = item.msg.key;
        if (!l.active(k)) continue;
        w.apply(l, item, clock) catch |err| {
            // Malformed, reordered or replayed datagrams cannot tear down a call.
            if (item.msg.tag == .udp or item.msg.tag == .audio) continue;
            failure(l, k, err);
        };
    }
    for (w.sessions) |*row| for (row) |*slot| {
        const s = if (slot.*) |*value| value else continue;
        const k = s.key;
        if (!l.active(k)) {
            w.close(slot, l, clock.ms);
            continue;
        }
        if (k.leg == 2 and !s.peer.announced and (row[1] == null or !row[1].?.peer.canTalk())) continue;
        s.peer.pump(clock.ms, clock.unix_us, Sink{ .session = s, .links = l }) catch |err| {
            failure(l, k, err);
            w.close(slot, null, 0);
            continue;
        };
        if (!s.announced and s.peer.canTalk()) {
            l.from_rtc.send(.{ .tag = .ready, .key = k }, "", "") catch continue;
            s.announced = true;
        }
    };
}

const Sink = struct {
    links: *mail.Links,
    session: *Session,
    closing: bool = false,
    pub fn description(s: Sink, sdp: []const u8) !void {
        const session = s.session;
        if (session.key.leg == 2) return s.links.from_rtc.send(.{ .key = session.key, .tag = .description }, sdp, "");
        try s.links.to_llm.send(.{ .key = session.key, .tag = .post, .transfer = session.transfer, .dictation = session.dictation }, sdp, session.instructions);
    }
    pub fn event(s: Sink, json: []const u8) !void {
        try s.links.from_rtc.send(.{ .key = s.session.key, .tag = .event }, json, "");
    }
    pub fn audio(s: Sink, p: Peer.Packet) !void {
        if (s.session.key.leg < 4 and p.payload.len <= 1200) try s.links.from_rtc.send(.{ .key = s.session.key, .tag = .audio, .header = p.header }, p.payload, "");
    }
    pub fn datagram(s: Sink, to: Ip, data: []const u8) !void {
        s.links.from_rtc.send(.{ .key = s.session.key, .tag = if (s.closing) .shutdown_udp else .udp, .remote = to }, data, "") catch {};
    }
};
