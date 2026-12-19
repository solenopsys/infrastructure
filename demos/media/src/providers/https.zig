//! Optional std.Io implementation for a hosted LLM worker.
const llm = @import("../workers/llm.zig");
const std = @import("std");
const api = @import("openai.zig");
fn request(client: *std.http.Client, a: std.mem.Allocator, token: []const u8, post: api.Request) ![]u8 {
    if (token.len == 0 or std.mem.indexOfAny(u8, token, "\r\n") != null) return error.InvalidToken;
    const auth = try std.fmt.allocPrint(a, "Bearer {s}", .{token});
    defer {
        std.crypto.secureZero(u8, auth);
        a.free(auth);
    }
    var req = try client.request(.POST, try std.Uri.parse("https://api.openai.com" ++ api.path), .{
        .headers = .{ .authorization = .{ .override = auth }, .content_type = .{ .override = post.content_type } },
        .redirect_behavior = .unhandled,
    });
    defer req.deinit();
    req.transfer_encoding = .{ .content_length = post.body.len };
    var body = try req.sendBodyUnflushed(&.{});
    try body.writer.writeAll(post.body);
    try body.end();
    try req.connection.?.flush();
    var head: [8192]u8 = undefined;
    var response = try req.receiveHead(&head);
    if (response.head.status != .created and response.head.status != .ok) return error.ProviderRejected;
    var transfer: [8192]u8 = undefined;
    var decompress: std.http.Decompress = undefined;
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    const reader = response.readerDecompressing(&transfer, &decompress, &window);
    const sdp = try reader.allocRemaining(a, .limited(65536));
    errdefer a.free(sdp);
    if (!std.mem.startsWith(u8, sdp, "v=0")) return error.InvalidAnswer;
    return sdp;
}

// Each job has an independent HTTP keep-alive pool. No io operations run
// on the SIP or WebRTC owner. Keep Pool at a stable address while installed.
pub const Pool = struct {
    jobs: []Job,
    io: std.Io,
    allocator: std.mem.Allocator,
    token: []const u8,
    const Job = struct {
        client: std.http.Client,
        future: ?std.Io.Future(anyerror!void) = null,
        done: std.atomic.Value(bool) = .init(false),
        arena: std.heap.ArenaAllocator,
        answer: ?[]const u8 = null,
        fn run(j: *Job, token: []const u8, post: ?api.Request) anyerror!void {
            defer j.done.store(true, .release);
            if (post) |body| {
                j.answer = try request(&j.client, j.arena.allocator(), token, body);
            } else {
                // request() dials and verifies TLS. No HTTP bytes until sendBody.
                var req = try j.client.request(.POST, try std.Uri.parse("https://api.openai.com" ++ api.path), .{});
                req.deinit();
            }
        }
    };
    pub fn init(io: std.Io, a: std.mem.Allocator, token: []const u8, n: usize) !Pool {
        if (n == 0 or n > 64) return error.BadPoolSize;
        if (token.len == 0 or std.mem.findAny(u8, token, "\r\n") != null) return error.InvalidToken;
        const jobs = try a.alloc(Job, n);
        for (jobs) |*j| j.* = .{ .client = .{ .allocator = a, .io = io }, .arena = .init(a) };
        return .{ .jobs = jobs, .io = io, .allocator = a, .token = token };
    }
    pub fn transport(p: *Pool) llm.Transport {
        return .{ .user = p, .count = p.jobs.len, .begin = begin, .poll = poll, .close = close };
    }
    fn begin(user: *anyopaque, i: usize, post: ?api.Request) !void {
        const p: *Pool = @ptrCast(@alignCast(user));
        const j = &p.jobs[i];
        if (j.future != null) return error.Busy;
        _ = j.arena.reset(.free_all);
        j.answer = null;
        const a = j.arena.allocator();
        const owned: ?api.Request = if (post) |body| .{ .content_type = try a.dupe(u8, body.content_type), .body = try a.dupe(u8, body.body) } else null;
        j.done.store(false, .monotonic);
        j.future = try p.io.concurrent(Job.run, .{ j, p.token, owned });
    }
    fn poll(user: *anyopaque, i: usize) !llm.Result {
        const p: *Pool = @ptrCast(@alignCast(user));
        const j = &p.jobs[i];
        if (!j.done.load(.acquire)) return .pending;
        defer j.future = null;
        try j.future.?.await(p.io);
        return if (j.answer) |sdp| .{ .answer = sdp } else .connected;
    }
    fn close(user: *anyopaque, i: usize) void {
        const p: *Pool = @ptrCast(@alignCast(user));
        const j = &p.jobs[i];
        if (j.future) |*f| f.cancel(p.io) catch {};
        j.client.deinit();
        j.arena.deinit();
        j.* = .{ .client = .{ .allocator = p.allocator, .io = p.io }, .arena = .init(p.allocator) };
    }
    pub fn deinit(p: *Pool) void {
        for (0..p.jobs.len) |i| close(p, i);
        p.allocator.free(p.jobs);
        p.* = undefined;
    }
};
