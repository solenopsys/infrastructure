// One producer and one consumer per edge. All payloads survive the sender's
// callback. A slot can be reused only after its reader publishes the tail.
const std = @import("std");
const Packet = @import("../media/rtp.zig");
const Allocator = std.mem.Allocator;
const Atomic = std.atomic.Value;
pub const Key = struct { slot: usize, id: u32, leg: u16 = 0 };
pub const Tag = enum {
    open,
    shutdown_udp,
    answer,
    command,
    udp,
    audio,
    ready,
    description,
    event,
    failure,
    incoming,
    transfer,
    ai,
    human,
    reject,
    ignore,
    post,
    external,
};
pub const Message = struct {
    key: Key,
    tag: Tag,
    remote: ?std.Io.net.IpAddress = null,
    header: ?Packet.Header = null,
    err: ?anyerror = null,
    ai: bool = false,
    transfer: bool = false,
    dictation: bool = false,
};
pub const Item = struct {
    msg: Message,
    inline_data: [1472]u8 = undefined,
    extra: ?[]u8 = null,
    len: usize = 0,
    split: usize = 0,
    pub fn bytes(item: *Item) []u8 {
        return item.extra orelse item.inline_data[0..item.len];
    }
    pub fn first(item: *Item) []u8 {
        return item.bytes()[0..item.split];
    }
    pub fn second(item: *Item) []u8 {
        return item.bytes()[item.split..];
    }
};
pub const Queue = struct {
    allocator: Allocator,
    items: []Item,
    head: Atomic(usize) align(64) = .init(0),
    tail: Atomic(usize) align(64) = .init(0),
    dropped: Atomic(usize) = .init(0),
    fn init(a: Allocator, n: usize) !Queue {
        return .{ .allocator = a, .items = try a.alloc(Item, n) };
    }
    fn deinit(q: *Queue) void {
        while (q.peek() != null) q.release();
        q.allocator.free(q.items);
    }
    pub fn send(q: *Queue, msg: Message, first: []const u8, second: []const u8) !void {
        const head = q.head.load(.monotonic);
        const used = head -% q.tail.load(.acquire);
        const media = msg.tag == .udp or msg.tag == .audio;
        if (used >= q.items.len or (media and used >= q.items.len - 16)) {
            _ = q.dropped.fetchAdd(1, .monotonic);
            return error.QueueFull;
        }
        if (first.len > 1024 * 1024 or second.len > 1024 * 1024) return error.TooLarge;
        const item = &q.items[head % q.items.len];
        item.* = .{ .msg = msg, .len = first.len + second.len, .split = first.len };
        if (item.len > item.inline_data.len) item.extra = try q.allocator.alloc(u8, item.len);
        @memcpy(item.first(), first);
        @memcpy(item.second(), second);
        q.head.store(head +% 1, .release);
    }
    pub fn peek(q: *Queue) ?*Item {
        const tail = q.tail.load(.monotonic);
        if (q.head.load(.acquire) == tail) return null;
        return &q.items[tail % q.items.len];
    }
    pub fn release(q: *Queue) void {
        const tail = q.tail.load(.monotonic);
        const item = &q.items[tail % q.items.len];
        if (item.extra) |buf| q.allocator.free(buf);
        q.tail.store(tail +% 1, .release);
    }
};

pub const Links = struct {
    live: [][6]Atomic(u32),
    archive: @import("recording.zig"),
    to_rtc: Queue,
    from_rtc: Queue,
    to_policy: Queue,
    from_policy: Queue,
    to_llm: Queue,
    from_llm: Queue,
    pub fn init(a: Allocator, n: usize) !Links {
        var self: Links = undefined;
        self.live = try a.alloc([6]Atomic(u32), n);
        errdefer a.free(self.live);
        for (self.live) |*row| row.* = @splat(.init(0));
        self.archive = try .init(a, n);
        errdefer self.archive.deinit();
        const names = .{ "to_rtc", "from_rtc", "to_policy", "from_policy", "to_llm", "from_llm" };
        var count: usize = 0;
        errdefer inline for (names, 0..) |name, i| {
            if (i < count) @field(self, name).deinit();
        };
        inline for (names, 0..) |name, i| {
            @field(self, name) = try Queue.init(a, if (i < 2) 256 else 64);
            count += 1;
        }
        return self;
    }
    pub fn active(l: *const Links, k: Key) bool {
        return l.live[k.slot][k.leg].load(.acquire) == k.id;
    }
    pub fn deinit(l: *Links) void {
        l.to_rtc.allocator.free(l.live);
        l.archive.deinit();
        inline for (.{ "to_rtc", "from_rtc", "to_policy", "from_policy", "to_llm", "from_llm" }) |name| @field(l, name).deinit();
    }
};
