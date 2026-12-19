// A slot owns one persistent provider connection. Only this routine calls
// Transport. A returned SDP is borrowed until the next operation on the slot.
const std = @import("std");
const api = @import("../providers/openai.zig");
const mail = @import("mail.zig");
const Worker = @This();
pub const Result = union(enum) { pending, connected, answer: []const u8 };
pub const Transport = struct {
    user: *anyopaque,
    count: usize,
    // null starts a TLS connection. Copy request bytes before returning.
    begin: *const fn (*anyopaque, usize, ?api.Request) anyerror!void,
    poll: *const fn (*anyopaque, usize) anyerror!Result,
    close: *const fn (*anyopaque, usize) void,
};
const Slot = struct {
    state: enum { cold, connecting, idle, busy } = .cold,
    key: ?mail.Key = null,
    deadline: i64 = 0,
    backoff: i64 = 250,
};
transport: ?Transport,
slots: []Slot,
allocator: std.mem.Allocator,
provider: api.Config,
random: std.Random.DefaultCsprng,

pub fn init(a: std.mem.Allocator, provider: api.Config, r: std.Random, t: ?Transport) !Worker {
    const n = if (t) |v| v.count else 0;
    if (t != null and (n == 0 or n > 64)) return error.BadPoolSize;
    var seed: [32]u8 = undefined;
    r.bytes(&seed);
    defer std.crypto.secureZero(u8, &seed);
    const slots = try a.alloc(Slot, n);
    @memset(slots, .{});
    return .{ .transport = t, .slots = slots, .allocator = a, .provider = provider, .random = .init(seed) };
}
pub fn deinit(w: *Worker) void {
    if (w.transport) |t| for (0..w.slots.len) |i| t.close(t.user, i);
    w.allocator.free(w.slots);
    std.crypto.secureZero(u8, std.mem.asBytes(&w.random));
}
fn failed(l: *mail.Links, k: mail.Key, err: anyerror) void {
    if (l.active(k)) l.from_llm.send(.{ .key = k, .tag = .failure, .err = err }, "", "") catch {};
}
fn reset(w: *Worker, l: *mail.Links, i: usize, now: i64, err: anyerror) void {
    const t = w.transport.?;
    const s = &w.slots[i];
    t.close(t.user, i);
    if (s.key) |k| failed(l, k, err);
    s.* = .{ .deadline = now + s.backoff, .backoff = @min(8000, s.backoff * 2) };
}
fn maintain(w: *Worker, l: *mail.Links, i: usize, now: i64) !void {
    const s = &w.slots[i];
    const t = w.transport.?;
    if (s.state == .cold) {
        if (now < s.deadline) return;
        try t.begin(t.user, i, null);
        s.state = .connecting;
        s.deadline = now + 10000;
        return;
    }
    if (s.state == .idle) {
        // Replenish unused slots before an idle proxy silently drops them.
        if (now >= s.deadline) {
            t.close(t.user, i);
            s.* = .{};
        }
        return;
    }
    if (s.key) |k| if (!l.active(k)) return error.CallClosed;
    if (now >= s.deadline) return error.ProviderTimeout;
    switch (try t.poll(t.user, i)) {
        .pending => {},
        .connected => {
            if (s.state != .connecting) return error.ProviderProtocol;
            s.state = .idle;
            s.deadline = now + 45000 + @as(i64, @intCast(i)) * 137;
        },
        .answer => |bytes| {
            const k = s.key orelse return error.ProviderProtocol;
            if (bytes.len > 65536 or !std.mem.startsWith(u8, bytes, "v=0")) return error.InvalidAnswer;
            try l.from_llm.send(.{ .key = k, .tag = .answer }, bytes, "");
            s.* = .{ .state = .idle, .deadline = now + 45000 };
        },
    }
}
fn submit(w: *Worker, l: *mail.Links, item: *mail.Item, now: i64, index: ?usize) !void {
    var arena = std.heap.ArenaAllocator.init(w.allocator);
    defer arena.deinit();
    var provider = w.provider;
    provider.instructions = item.second();
    const post = try api.request(arena.allocator(), w.random.random(), provider, item.first(), item.msg.transfer, item.msg.dictation);
    if (w.transport) |t| {
        const i = index.?;
        try t.begin(t.user, i, post);
        w.slots[i].state = .busy;
        w.slots[i].key = item.msg.key;
        w.slots[i].deadline = now + 20000;
    } else try l.from_llm.send(.{ .key = item.msg.key, .tag = .external }, post.content_type, post.body);
}
pub fn poll(w: *Worker, l: *mail.Links, now: i64, budget: usize) void {
    for (0..w.slots.len) |i| w.maintain(l, i, now) catch |err| w.reset(l, i, now, err);
    for (0..budget) |_| {
        const item = l.to_llm.peek() orelse break;
        if (!l.active(item.msg.key)) {
            l.to_llm.release();
            continue;
        }
        const index: ?usize = for (w.slots, 0..) |s, i| {
            if (s.state == .idle) break i;
        } else null;
        if (w.transport != null and index == null) break;
        w.submit(l, item, now, index) catch |err| {
            if (index) |i| w.reset(l, i, now, err);
            failed(l, item.msg.key, err);
        };
        l.to_llm.release();
    }
}
