// SIP and call-control owner. Other workers never borrow Call or dialog pointers.
const mail = @import("workers/mail.zig");
const std = @import("std");
const Ip = std.Io.net.IpAddress;
const Allocator = std.mem.Allocator;
const sip = @import("sip/dialog.zig");
const Packet = @import("media/rtp.zig");
const media = @import("media/stream.zig");
const ai = @import("providers/openai.zig");
const eq = sip.eq;
pub const Gateway = @This();
pub const Clock = struct { ms: i64, unix_us: i64 };
pub const Datagram = struct { local_port: u16, remote: Ip, bytes: []const u8 };
pub const ports_per_call = 6;
pub const Direction = enum(u1) { caller, assistant };
pub const Output = struct {
    id: u32,
    scope: []const u8,
    // 0 for the main session, 1/2 for isolated caller/operator transcription.
    provider_id: u8 = 0,
    value: union(enum) {
        udp: Datagram,
        browser_answer: []const u8,
        realtime_post: ai.Request,
        event: []const u8,
        recording: struct { direction: Direction, index: u32, webm: []const u8 },
        started,
        transferred,
        ended,
        failure: anyerror,
    },
};
pub const Config = struct {
    allocator: Allocator,
    random: std.Random,
    identity: ?@import("rtc/dtls.zig").Identity = null,
    ip: []const u8,
    sip_port: u16 = 5060,
    first_media_port: u16 = 20000,
    capacity: u16 = 16,
    routes: []const sip.Route = &.{},
    ice_servers: []const @import("rtc/peer.zig").Server = &.{},
    provider: ai.Config = .{},
    transcribe_human: bool = false,
    recording_bytes: usize = 64 * 1024,
    idle_ms: i64 = 120_000,
};
pub const Consumer = struct { user: *anyopaque, emit: *const fn (*anyopaque, Output) void };
links: *mail.Links,
consumer: Consumer,
cfg: Config,
slots: []?*Call,
next_id: u32 = 1,

pub fn init(cfg: Config, consumer: Consumer, links: *mail.Links) !Gateway {
    _ = try Ip.parseIp4(cfg.ip, cfg.sip_port);
    const end = @as(u32, cfg.first_media_port) + @as(u32, cfg.capacity) * ports_per_call;
    if (cfg.capacity == 0 or cfg.sip_port == 0 or cfg.first_media_port == 0 or end > 65536 or
        (cfg.sip_port >= cfg.first_media_port and cfg.sip_port < end) or (cfg.recording_bytes != 0 and cfg.recording_bytes < 1200)) return error.InvalidConfig;
    for (cfg.routes, 0..) |route, i| {
        if (route.scope.len == 0 or route.number.len == 0 or (!route.ai and route.trunk == null)) return error.BadRoute;
        for (cfg.routes[0..i]) |prev| if (prev.source.eql(&route.source) and eq(prev.number, route.number)) return error.DuplicateRoute;
    }
    const slots = try cfg.allocator.alloc(?*Call, cfg.capacity);
    @memset(slots, null);
    return .{ .links = links, .consumer = consumer, .cfg = cfg, .slots = slots };
}
pub fn deinit(g: *Gateway) void {
    for (g.slots) |slot| if (slot) |c| c.stop(null);
    g.links.archive.poll(g.links.archive.jobs.len);
    g.completions();
    g.cfg.allocator.free(g.slots);
    g.* = undefined;
}
fn allocate(g: *Gateway, scope: []const u8, clock: Clock) !*Call {
    if (scope.len == 0 or scope.len > 256) return error.MissingScope;
    const index = for (g.slots, 0..) |slot, i| {
        if (slot == null) break i;
    } else return error.Busy;
    if (g.next_id == 0) return error.IdExhausted;
    const a = g.cfg.allocator;
    const c = try a.create(Call);
    errdefer a.destroy(c);
    c.* = .{ .gateway = g, .arena = .init(a), .index = index, .id = g.next_id, .clock = clock, .scope = undefined, .base = g.cfg.first_media_port + @as(u16, @intCast(index)) * ports_per_call, .provider = g.cfg.provider, .setup_deadline = clock.ms + 32000, .last = clock.ms, .streams = .{ .init(g.cfg.random), .init(g.cfg.random) } };
    errdefer c.arena.deinit();
    c.scope = try c.arena.allocator().dupe(u8, scope);
    g.next_id +%= 1;
    g.slots[index] = c;
    g.links.live[index][0].store(c.id, .release);
    return c;
}
fn lookup(g: *Gateway, id: u32, scope: []const u8) !*Call {
    for (g.slots) |slot| if (slot) |c| {
        if (c.id == id and eq(c.scope, scope)) return c;
    };
    return error.UnknownCall;
}
pub fn browser(g: *Gateway, scope: []const u8, offer: []const u8, instructions: []const u8, dictation: bool, clock: Clock) !u32 {
    if (offer.len > 65536 or instructions.len > 65536) return error.TooLarge;
    if (g.cfg.identity == null) return error.MissingIdentity;
    const c = try g.allocate(scope, clock);
    errdefer c.stop(error.SetupFailed);
    c.dictation = dictation;
    c.provider.instructions = try c.arena.allocator().dupe(u8, instructions);
    c.offer = try c.arena.allocator().dupe(u8, offer);
    try c.requestPolicy(true, null);
    return c.id;
}
pub fn answer(g: *Gateway, scope: []const u8, id: u32, sdp: []const u8, clock: Clock) !void {
    return g.providerAnswer(scope, id, 0, sdp, clock);
}
pub fn providerAnswer(g: *Gateway, scope: []const u8, id: u32, provider_id: u32, sdp: []const u8, clock: Clock) !void {
    const c = try g.lookup(id, scope);
    if (provider_id > 2) return error.NoProvider;
    c.clock = clock;
    const leg: u16 = @intCast(3 + provider_id);
    if (!c.enabled[leg - 2] or c.answered[provider_id] or sdp.len > 65536) return error.InvalidAnswer;
    try g.links.to_rtc.send(.{ .key = c.key(leg), .tag = .answer }, sdp, "");
    c.answered[provider_id] = true;
}
pub fn command(g: *Gateway, scope: []const u8, id: u32, json: []const u8, _: i64) !void {
    const c = try g.lookup(id, scope);
    try c.commandText(json);
}
pub fn stopDictation(g: *Gateway, scope: []const u8, id: u32, now: i64) !void {
    const c = try g.lookup(id, scope);
    if (!c.dictation) return error.NotDictation;
    if (c.finish_at != null) return;
    if (c.ready[1]) try c.commandText("{\"type\":\"input_audio_buffer.commit\"}");
    c.finish_at = now + 3000;
}
pub fn hangup(g: *Gateway, scope: []const u8, id: u32) !void {
    const c = try g.lookup(id, scope);
    c.stop(null);
}
fn completions(g: *Gateway) void {
    while (g.links.archive.take()) |job| {
        const scope = job.scope[0..job.len];
        var output = Output{ .id = job.id, .scope = scope, .value = undefined };
        if (job.result) |bytes| {
            defer g.cfg.allocator.free(bytes);
            output.value = .{ .recording = .{ .direction = @fromBackingInt(@intCast(job.direction)), .index = job.index, .webm = bytes } };
            g.consumer.emit(g.consumer.user, output);
        } else |err| {
            output.value = .{ .failure = err };
            g.consumer.emit(g.consumer.user, output);
        }
        if (job.last) {
            output.value = .ended;
            g.consumer.emit(g.consumer.user, output);
        }
        job.id = 0;
    }
}
pub fn tick(g: *Gateway, clock: Clock) void {
    g.completions();
    g.drain(&g.links.from_policy, clock, 64);
    g.drain(&g.links.from_llm, clock, 64);
    g.drain(&g.links.from_rtc, clock, 256);
    for (g.slots) |slot| if (slot) |c| {
        c.clock = clock;
        if (c.finish_at) |end| if (clock.ms >= end) {
            c.stop(null);
            continue;
        };
        c.pump() catch |err| c.stop(err);
    };
}
pub fn receive(g: *Gateway, port: u16, remote: Ip, data: []const u8, clock: Clock) !void {
    if (port == g.cfg.sip_port) return g.signal(remote, data, clock);
    if (port < g.cfg.first_media_port) return;
    const idx = (port - g.cfg.first_media_port) / ports_per_call;
    if (idx >= g.slots.len) return;
    const c = g.slots[idx] orelse return;
    c.clock = clock;
    const leg = port - c.base;
    if (leg < 2) {
        const dialog = if (leg == 0) if (c.inbound) |*d| d else return else if (c.outbound) |*d| d else return;
        if (dialog.state != .established and dialog.state != .awaiting_ack) return;
        const audio = dialog.audio orelse return;
        if (!remote.eql(&audio.remote)) return;
        const p = Packet.parse(data) catch return;
        if (p.header.payload_type != audio.pt) return;
        return c.audio(if (leg == 0) .caller else .assistant, p);
    }
    if (c.enabled[leg - 2]) try g.links.to_rtc.send(.{ .key = c.key(leg), .tag = .udp, .remote = remote }, data, "");
}
fn drain(g: *Gateway, q: *mail.Queue, clock: Clock, budget: usize) void {
    for (0..budget) |_| {
        const item = q.peek() orelse break;
        defer q.release();
        const k = item.msg.key;
        if (item.msg.tag == .shutdown_udp) {
            if (g.slots[k.slot]) |current| if (current.id != k.id) continue;
            const port = g.cfg.first_media_port + @as(u16, @intCast(k.slot)) * ports_per_call + k.leg;
            g.consumer.emit(g.consumer.user, .{ .id = k.id, .scope = "", .value = .{ .udp = .{ .local_port = port, .remote = item.msg.remote.?, .bytes = item.first() } } });
            continue;
        }
        const c = g.slots[k.slot] orelse continue;
        if (c.id != k.id) continue;
        if (k.leg >= 2 and !c.enabled[k.leg - 2]) continue;
        c.clock = clock;
        c.result(item) catch |err| {
            if (k.leg >= 4) c.dropTap(k.leg - 4, err) else if (item.msg.transfer and k.leg == 0) c.emit(.{ .failure = err }) else c.stop(err);
        };
    }
}

fn reject(g: *Gateway, remote: Ip, m: *const sip.Message, status: []const u8) !void {
    var buf: [8192]u8 = undefined;
    const bytes = try sip.response(&buf, m, status, g.cfg.random.int(u64), .{ .ip = g.cfg.ip, .port = g.cfg.sip_port, .media_port = 0 }, "");
    g.consumer.emit(g.consumer.user, .{ .id = 0, .scope = "", .value = .{ .udp = .{ .local_port = g.cfg.sip_port, .remote = remote, .bytes = bytes } } });
}
fn signal(g: *Gateway, remote: Ip, raw: []const u8, clock: Clock) !void {
    const m = try sip.parse(raw);
    for (g.slots) |slot| if (slot) |c| {
        const incoming = if (c.inbound) |*d| d.matches(&m, remote) else false;
        const outgoing = if (c.outbound) |*d| d.matches(&m, remote) else false;
        if (!incoming and !outgoing) continue;
        c.clock = clock;
        const end = c.onSip(&m, incoming) catch |err| {
            c.stop(err);
            return;
        };
        if (end) c.stop(null);
        return;
    };
    if (m.isResponse() or eq(m.method, "ACK")) return;
    if (eq(m.method, "OPTIONS")) return g.reject(remote, &m, "200 OK");
    if (!eq(m.method, "INVITE")) return g.reject(remote, &m, "481 Call/Transaction Does Not Exist");
    const route = for (g.cfg.routes) |r| {
        if (remote.eql(&r.source) and eq(sip.number(&m), r.number)) break r;
    } else return g.reject(remote, &m, "403 Forbidden");
    _ = sip.Audio.negotiate(&m) catch return g.reject(remote, &m, "488 Not Acceptable Here");
    const c = g.allocate(route.scope, clock) catch return g.reject(remote, &m, "503 Service Unavailable");
    errdefer c.stop(error.SetupFailed);
    c.trunk = route.trunk;
    if (route.instructions.len > 0) c.provider.instructions = route.instructions;
    c.inbound = try sip.inbound(c.arena.allocator(), raw, remote, c.local(0), g.cfg.random.int(u64));
    try c.reply(&c.inbound.?, &m, "100 Trying");
    c.number = route.number;
    c.caller = try c.arena.allocator().dupe(u8, @import("sip/message.zig").extractPhone(m.getHeader("from")));
    try c.requestPolicy(route.ai, null);
    try c.pump();
}
const Value = @FieldType(Output, "value");
const Call = struct {
    gateway: *Gateway,
    arena: std.heap.ArenaAllocator,
    index: usize,
    id: u32,
    scope: []const u8,
    clock: Clock,
    base: u16,
    provider: ai.Config,
    trunk: ?sip.Trunk = null,
    inbound: ?sip = null,
    outbound: ?sip = null,
    number: []const u8 = "",
    enabled: [4]bool = @splat(false),
    ready: [4]bool = @splat(false),
    answered: [3]bool = @splat(false),
    dictation: bool = false,
    finish_at: ?i64 = null,
    tap_deadline: i64 = 0,
    caller: []const u8 = "",
    offer: ?[]const u8 = null,
    transfer_context: ?[]const u8 = null,
    started: bool = false,
    setup_deadline: i64,
    last: i64,
    streams: [2]media.Stream,
    latest: ?*@import("workers/recording.zig").Job = null,
    recordings: [2]?media.Recorder = .{ null, null },
    segments: [2]u32 = .{ 0, 0 },

    fn emit(c: *Call, v: Value) void {
        const consumer = c.gateway.consumer;
        consumer.emit(consumer.user, .{ .scope = c.scope, .id = c.id, .value = v });
    }
    fn local(c: *Call, offset: u16) sip.Local {
        return .{ .ip = c.gateway.cfg.ip, .port = c.gateway.cfg.sip_port, .media_port = c.base + offset };
    }
    fn key(c: *Call, leg: u16) mail.Key {
        return .{ .slot = c.index, .id = c.id, .leg = leg };
    }
    fn open(c: *Call, leg: u16, offer: []const u8) !void {
        if (c.gateway.cfg.identity == null) return error.MissingIdentity;
        const generation = &c.gateway.links.live[c.index][leg];
        generation.store(c.id, .release);
        errdefer generation.store(0, .release);
        try c.gateway.links.to_rtc.send(.{ .key = c.key(leg), .tag = .open, .transfer = leg == 3 and c.trunk != null, .dictation = c.dictation or leg >= 4 }, offer, if (leg == 3) c.provider.instructions else "");
        c.enabled[leg - 2] = true;
    }
    fn close(c: *Call, leg: u16) void {
        c.enabled[leg - 2] = false;
        c.ready[leg - 2] = false;
        c.gateway.links.live[c.index][leg].store(0, .release);
    }
    fn commandText(c: *Call, json: []const u8) !void {
        if (!c.ready[1]) return error.NoProvider;
        if (json.len == 0 or json.len > 65536) return error.BadCommand;
        try c.gateway.links.to_rtc.send(.{ .key = c.key(3), .tag = .command }, json, "");
    }
    fn providerEvent(c: *Call, leg: u16, v: Value) void {
        const consumer = c.gateway.consumer;
        consumer.emit(consumer.user, .{ .scope = c.scope, .id = c.id, .provider_id = @intCast(leg - 3), .value = v });
    }
    fn requestPolicy(c: *Call, allow_ai: bool, event: ?[]const u8) !void {
        const kind: []const u8 = if (event != null) "transfer" else if (c.dictation) "dictation" else if (c.offer != null) "browser" else "incoming";
        const context = c.transfer_context orelse try std.json.Stringify.valueAlloc(c.arena.allocator(), .{
            .kind = kind,
            .scope = c.scope,
            .id = c.id,
            .caller = c.caller,
            .dialed = c.number,
            .trunk = c.trunk != null,
            .ai = allow_ai,
        }, .{});
        if (event != null) c.transfer_context = context;
        try c.gateway.links.to_policy.send(.{ .key = c.key(0), .tag = if (event != null) .transfer else .incoming, .ai = allow_ai, .transfer = c.trunk != null }, context, event orelse "");
    }
    fn result(c: *Call, item: *mail.Item) !void {
        const m = item.msg;
        const leg = m.key.leg;
        switch (m.tag) {
            .ai => {
                if (c.offer) |offer| try c.open(2, offer);
                try c.open(3, "");
            },
            .human => if (!m.transfer or (c.enabled[1] and c.started and c.outbound == null)) try c.dial(),
            .reject, .ignore => if (!m.transfer) {
                if (c.inbound == null) return error.PolicyRejected;
                const d = &c.inbound.?;
                const req = try sip.parse(d.original);
                try c.reply(d, &req, "403 Forbidden");
                d.state = .ended;
                c.stop(null);
            },
            .ready => {
                c.ready[leg - 2] = true;
                if (c.ready[1] and (!c.enabled[0] or c.ready[0])) try c.activate();
            },
            .description => c.emit(.{ .browser_answer = item.first() }),
            .udp => c.udp(c.base + leg, m.remote.?, item.first()),
            .audio => try c.audio(if (leg == 2) .caller else .assistant, .{ .header = m.header.?, .payload = item.first() }),
            .external => c.providerEvent(leg, .{ .realtime_post = .{ .content_type = item.first(), .body = item.second() } }),
            .answer => try c.gateway.providerAnswer(c.scope, c.id, leg - 3, item.first(), c.clock),
            .event => {
                c.providerEvent(leg, .{ .event = item.first() });
                if (leg != 3 or c.trunk == null or c.inbound == null or !c.started or c.outbound != null) return;
                c.requestPolicy(true, item.first()) catch |err| c.emit(.{ .failure = err });
            },
            .failure => return m.err.?,
            else => unreachable,
        }
    }
    fn udp(c: *Call, port: u16, to: Ip, bytes: []const u8) void {
        c.emit(.{ .udp = .{ .local_port = port, .remote = to, .bytes = bytes } });
    }
    fn resend(c: *Call, d: *const sip) void {
        c.udp(d.local.port, d.peer, d.cached[0..d.len]);
    }
    fn reply(c: *Call, d: *const sip, m: *const sip.Message, status: []const u8) !void {
        var buf: [8192]u8 = undefined;
        c.udp(d.local.port, d.peer, try sip.response(&buf, m, status, d.tag, d.local, ""));
    }
    fn send(c: *Call, d: *const sip, method: []const u8, to: []const u8) !void {
        var buf: [8192]u8 = undefined;
        c.udp(d.local.port, d.peer, try d.request(&buf, method, to, "", ""));
    }
    fn dial(c: *Call) !void {
        const trunk = c.trunk orelse return error.MissingTrunk;
        if (c.outbound != null) return;
        c.outbound = try sip.outbound(c.arena.allocator(), trunk, c.local(1), c.gateway.cfg.random.int(u64));
        const d = &c.outbound.?;
        try d.invite(c.clock.ms, "");
        c.resend(d);
        c.setup_deadline = c.clock.ms + 32000;
    }
    fn onSip(c: *Call, m: *const sip.Message, incoming: bool) !bool {
        const d = if (incoming) &c.inbound.? else &c.outbound.?;
        if (!m.isResponse()) {
            if (eq(m.method, "ACK")) {
                if (incoming and d.state == .awaiting_ack and try d.sameInvite(m)) {
                    d.state = .established;
                    d.retry_at = null;
                }
                return false;
            }
            if (eq(m.method, "BYE")) {
                try c.reply(d, m, "200 OK");
                d.state = .ended;
                return true;
            }
            if (eq(m.method, "CANCEL") and incoming and d.state == .pending and try d.sameInvite(m)) {
                const original = try sip.parse(d.original);
                try c.reply(d, m, "200 OK");
                try c.reply(d, &original, "487 Request Terminated");
                d.state = .ended;
                return true;
            }
            if (eq(m.method, "INVITE") and incoming) {
                const original = try sip.parse(d.original);
                if (!eq(m.getHeader("cseq"), original.getHeader("cseq"))) try c.reply(d, m, "488 Not Acceptable Here") else if (d.len == 0) try c.reply(d, m, "100 Trying") else c.resend(d);
                return false;
            }
            try c.reply(d, m, "481 Call/Transaction Does Not Exist");
            return false;
        }
        if (incoming) return false;
        var seq: [40]u8 = undefined;
        if (!eq(m.getHeader("cseq"), try std.fmt.bufPrint(&seq, "{d} INVITE", .{d.cseq}))) return false;
        if (d.state == .established) {
            if (m.status_code >= 200 and m.status_code < 300) try c.send(d, "ACK", d.to);
            return false;
        }
        if (m.status_code < 200) {
            d.state = .ringing;
            d.retry_at = null;
            return false;
        }
        const a = c.arena.allocator();
        if (m.status_code >= 300) {
            try c.send(d, "ACK", m.getHeader("to"));
            const proxy = m.status_code == 407;
            if ((proxy or m.status_code == 401) and d.cseq == 1 and c.trunk.?.auth != null) {
                const auth = try sip.digest.buildAuthorizationHeader(c.gateway.cfg.random, a, m.getHeader(if (proxy) "proxy-authenticate" else "www-authenticate"), c.trunk.?.auth.?, "INVITE", d.target, proxy);
                d.cseq += 1;
                d.branch +%= 1;
                try d.invite(c.clock.ms, auth);
                c.resend(d);
                return false;
            }
            d.state = .ended;
            if (c.enabled[1]) {
                c.outbound = null;
                c.emit(.{ .failure = error.TransferRejected });
                return false;
            }
            return error.DialRejected;
        }
        try d.answered(a, m);
        try c.send(d, "ACK", d.to);
        d.audio = try sip.Audio.negotiate(m);
        if (c.enabled[1]) {
            c.close(3);
            c.emit(.transferred);
        }
        try c.activate();
        if (c.gateway.cfg.transcribe_human) {
            c.tap_deadline = c.clock.ms + 32000;
            for (4..6) |leg| c.open(@intCast(leg), "") catch |err| c.providerEvent(@intCast(leg), .{ .failure = err });
        }
        return false;
    }
    fn dropTap(c: *Call, i: usize, err: anyerror) void {
        const leg: u16 = @intCast(i + 4);
        c.close(leg);
        c.providerEvent(leg, .{ .failure = err });
    }
    fn activate(c: *Call) !void {
        if (c.started) return;
        if (c.inbound) |*d| {
            try d.accept(c.clock.ms);
            c.resend(d);
            c.setup_deadline = c.clock.ms + 32000;
        }
        if (c.enabled[1] and !c.dictation) try c.commandText(ai.greeting);
        c.started = true;
        c.last = c.clock.ms;
        c.emit(.started);
    }
    fn pump(c: *Call) !void {
        const now = c.clock.ms;
        if (now >= c.setup_deadline) {
            if (!c.started or (c.inbound != null and c.inbound.?.state == .awaiting_ack)) return error.SetupTimeout;
            if (c.outbound) |*d| if (d.state != .established) {
                try c.send(d, "CANCEL", d.to);
                c.outbound = null;
                c.emit(.{ .failure = error.TransferTimeout });
            };
        }
        if (c.started and now - c.last > c.gateway.cfg.idle_ms) return error.IdleTimeout;
        if (c.inbound) |*d| if (d.due(now)) c.resend(d);
        if (c.outbound) |*d| if (d.due(now)) c.resend(d);
        if (now >= c.tap_deadline) for (2..4) |i| {
            if (c.enabled[i] and !c.ready[i]) c.dropTap(i - 2, error.SetupTimeout);
        };
    }
    fn flush(c: *Call, i: usize) !void {
        const recorder = c.recordings[i] orelse return;
        if (recorder.count == 0) return;
        c.latest = try c.gateway.links.archive.submit(c.id, c.scope, i, c.segments[i], recorder);
        c.recordings[i] = null;
        c.segments[i] +%= 1;
    }
    fn record(c: *Call, i: usize, p: Packet) !void {
        const cfg = &c.gateway.cfg;
        if (c.dictation or cfg.recording_bytes == 0) return;
        if (c.recordings[i]) |*recorder| {
            if (recorder.append(p)) return;
            try c.flush(i);
        }
        c.recordings[i] = try .init(cfg.allocator, cfg.recording_bytes);
        if (!c.recordings[i].?.append(p)) return error.RecordingFull;
    }
    fn audio(c: *Call, dir: Direction, p: Packet) !void {
        if (!c.started or c.finish_at != null or (c.dictation and dir == .assistant)) return;
        const caller = dir == .caller;
        const i = @backingInt(dir);
        const dialog: ?*const sip = if (caller) (if (!c.enabled[1] and c.outbound != null) &c.outbound.? else null) else (if (c.inbound != null) &c.inbound.? else null);
        const pt = if (dialog) |d| (d.audio orelse return).pt else 111;
        const packet = c.streams[i].map(p, pt) orelse return;
        c.last = c.clock.ms;
        var buf: [2048]u8 = undefined;
        if (dialog) |d| {
            var w = std.Io.Writer.fixed(&buf);
            try packet.write(&w);
            c.udp(d.local.media_port, d.audio.?.remote, w.buffered());
        } else {
            const leg: u16 = if (caller) 3 else 2;
            if (!c.ready[leg - 2]) return;
            c.forward(leg, packet);
        }
        if (c.ready[2 + @as(usize, i)]) c.forward(4 + @as(u16, i), packet);
        c.record(i, packet) catch |err| c.emit(.{ .failure = err });
    }
    fn forward(c: *Call, leg: u16, p: Packet) void {
        c.gateway.links.to_rtc.send(.{ .key = c.key(leg), .tag = .audio, .header = p.header }, p.payload, "") catch {};
    }
    fn stop(c: *Call, reason: ?anyerror) void {
        const a = c.gateway.cfg.allocator;
        if (reason) |err| c.emit(.{ .failure = err });
        if (c.inbound) |*d| switch (d.state) {
            .pending => if (sip.parse(d.original)) |m| {
                c.reply(d, &m, "503 Service Unavailable") catch {};
            } else |_| {},
            .established, .awaiting_ack => c.send(d, "BYE", d.to) catch {},
            else => {},
        };
        if (c.outbound) |*d| switch (d.state) {
            .pending, .ringing => c.send(d, "CANCEL", d.to) catch {},
            .established => c.send(d, "BYE", d.to) catch {},
            else => {},
        };
        for (&c.gateway.links.live[c.index]) |*generation| generation.store(0, .release);
        for (&c.recordings, 0..) |*slot, i| {
            c.flush(i) catch |err| c.emit(.{ .failure = err });
            if (slot.*) |*recorder| recorder.deinit(a);
        }
        if (c.latest != null and c.latest.?.id == c.id) c.latest.?.last = true else c.emit(.ended);
        c.gateway.slots[c.index] = null;
        c.arena.deinit();
        a.destroy(c);
    }
};
