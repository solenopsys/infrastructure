const std = @import("std");
const rt = @import("rutineset");
const Gateway = @import("gateway.zig");
const Routine = @import("routine.zig");
const Network = @import("network.zig");

const mail = @import("workers/mail.zig");
const WebRTC = @import("workers/webrtc.zig");
const Policy = @import("workers/policy.zig");
const Llm = @import("workers/llm.zig");
const Role = Routine.Role;
const Atomic = std.atomic.Value(usize);
pub const Endpoints = struct {
    sip: rt.Endpoint,
    webrtc: rt.Endpoint,
    policy: rt.Endpoint,
    llm: rt.Endpoint,
    recording: rt.Endpoint,
    network: rt.Endpoint,
    timer: rt.Endpoint,
    signaling: rt.Endpoint,
    provider: rt.Endpoint,
};
pub const Options = struct {
    policy_bytecode: []const u8 = Policy.bytecode,
    transport: ?Llm.Transport = null,
};
pub const Notice = struct {
    owner: std.heap.ArenaAllocator,
    output: Gateway.Output,
    pub fn deinit(n: *Notice) void {
        n.owner.deinit();
        n.* = undefined;
    }
    fn copy(allocator: std.mem.Allocator, out: Gateway.Output) !Notice {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        var event = out;
        event.scope = try a.dupe(u8, out.scope);
        event.value = switch (out.value) {
            .udp => unreachable,
            .realtime_post => |p| .{ .realtime_post = .{ .content_type = try a.dupe(u8, p.content_type), .body = try a.dupe(u8, p.body) } },
            .browser_answer => |bytes| .{ .browser_answer = try a.dupe(u8, bytes) },
            .event => |bytes| .{ .event = try a.dupe(u8, bytes) },
            .recording => |r| .{ .recording = .{ .webm = try a.dupe(u8, r.webm), .index = r.index, .direction = r.direction } },
            else => out.value,
        };
        return .{ .owner = arena, .output = event };
    }
};
pub fn Application(comptime Bus: type) type {
    return struct {
        const Self = @This();
        bus: *Bus,
        link: Network,
        gateway: Gateway,
        links: mail.Links,
        rtc: WebRTC,
        policy: Policy,
        llm: Llm,
        routines: [Routine.count]Routine,
        handlers: [Routine.count]rt.Routine,
        notices: []Notice,
        head: Atomic = .init(0),
        tail: Atomic = .init(0),
        dropped_notices: Atomic = .init(0),

        pub fn init(self: *Self, bus: *Bus, link: Network, ep: Endpoints, cfg: Gateway.Config) !void {
            try self.initWith(bus, link, ep, cfg, .{});
        }
        pub fn initWith(self: *Self, bus: *Bus, link: Network, ep: Endpoints, cfg: Gateway.Config, options: Options) !void {
            const ip = try std.Io.net.IpAddress.parseIp4(cfg.ip, 0);
            if (!std.mem.eql(u8, &ip.ip4.bytes, &link.ip)) return error.WrongAddress;
            const ids = [_]rt.Endpoint{ ep.sip, ep.webrtc, ep.policy, ep.llm, ep.recording, ep.network, ep.timer, ep.signaling, ep.provider };
            for (ids, 0..) |id, i| if (id == 0 or std.mem.findScalar(rt.Endpoint, ids[0..i], id) != null) return error.DuplicateEndpoint;
            const a = cfg.allocator;
            self.* = .{
                .bus = bus,
                .link = link,
                .links = try mail.Links.init(a, cfg.capacity),
                .gateway = undefined,
                .rtc = undefined,
                .policy = undefined,
                .llm = undefined,
                .handlers = undefined,
                .routines = undefined,
                .notices = undefined,
            };
            errdefer self.links.deinit();
            self.notices = try a.alloc(Notice, 256);
            errdefer a.free(self.notices);
            self.gateway = try Gateway.init(cfg, .{ .user = self, .emit = output }, &self.links);
            errdefer self.gateway.deinit();
            self.rtc = try WebRTC.init(cfg);
            errdefer self.rtc.deinit();
            self.policy = try Policy.init(a, options.policy_bytecode);
            errdefer self.policy.deinit();
            self.llm = try Llm.init(a, cfg.provider, cfg.random, options.transport);
            for (&self.routines, 0..) |*r, i| {
                r.* = .{
                    .role = @fromBackingInt(@intCast(i)),
                    .user = self,
                    .work = work,
                    .gateway = if (i == 0) &self.gateway else null,
                    .network = ep.network,
                    .timer = ep.timer,
                    .signaling = ep.signaling,
                    .provider = ep.provider,
                };
                self.handlers[i] = r.descriptor(ids[i]);
            }
        }
        // One cooperative Owner, or one independent Owner per role via setFor.
        pub fn set(self: *Self, id: rt.SetId) rt.RutineSet {
            return .{ .id = id, .routines = &self.handlers, .autostart = true };
        }
        pub fn setFor(self: *Self, role: Role, id: rt.SetId) rt.RutineSet {
            const i = @backingInt(role);
            return .{ .id = id, .routines = self.handlers[i..][0..1], .autostart = true };
        }
        fn work(user: *anyopaque, role: Role, clock: Gateway.Clock, budget: usize) void {
            const self: *Self = @ptrCast(@alignCast(user));
            switch (role) {
                .sip => self.link.poll(self.bus, &self.gateway, clock, budget),
                .webrtc => self.rtc.poll(&self.links, clock, budget),
                .policy => self.policy.poll(&self.links, budget),
                .recording => self.links.archive.poll(@min(budget, 8)),
                .llm => self.llm.poll(&self.links, clock.ms, budget),
            }
        }
        pub fn step(self: *Self, role: Role, clock: Gateway.Clock, budget: usize) void {
            self.routines[@backingInt(role)].step(clock, budget);
        }
        pub fn poll(self: *Self, clock: Gateway.Clock, budget: usize) void {
            for (&self.routines) |*r| r.step(clock, budget);
        }
        pub fn take(self: *Self) ?Notice {
            const tail = self.tail.load(.monotonic);
            if (tail == self.head.load(.acquire)) return null;
            const notice = self.notices[tail % self.notices.len];
            self.tail.store(tail +% 1, .release);
            return notice;
        }
        fn output(user: *anyopaque, out: Gateway.Output) void {
            const self: *Self = @ptrCast(@alignCast(user));
            if (out.value == .udp) {
                if (!self.link.transmit(self.bus, out.value.udp)) self.link.dropped += 1;
                return;
            }
            const head = self.head.load(.monotonic);
            if (head -% self.tail.load(.acquire) >= self.notices.len) {
                _ = self.dropped_notices.fetchAdd(1, .monotonic);
                return;
            }
            self.notices[head % self.notices.len] = Notice.copy(self.gateway.cfg.allocator, out) catch {
                _ = self.dropped_notices.fetchAdd(1, .monotonic);
                return;
            };
            self.head.store(head +% 1, .release);
        }
        // Stop all role executors and the notice consumer before teardown.
        pub fn deinit(self: *Self) void {
            const a = self.gateway.cfg.allocator;
            self.gateway.deinit();
            self.rtc.deinit();
            self.policy.deinit();
            self.llm.deinit();
            self.links.deinit();
            while (self.take()) |v| {
                var notice = v;
                notice.deinit();
            }
            a.free(self.notices);
            self.* = undefined;
        }
    };
}
