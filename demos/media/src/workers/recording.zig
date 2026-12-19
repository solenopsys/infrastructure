// Ownership moves SIP -> WebM -> SIP. The ordered completion cursor lets
// the owner delay "ended" until the last segment even after port reuse.
const std = @import("std");
const Recorder = @import("../media/stream.zig").Recorder;
const Ring = @This();
const Cursor = std.atomic.Value(usize);
allocator: std.mem.Allocator,
jobs: []Job,
submitted: Cursor align(64) = .init(0),
completed: Cursor align(64) = .init(0),
taken: usize = 0, // only accessed by SIP
pub const Job = struct {
    id: u32,
    scope: [256]u8 = undefined,
    len: usize,
    index: u32,
    direction: usize,
    recorder: Recorder,
    result: anyerror![]u8 = undefined,
    last: bool = false, // only accessed by SIP
};
pub fn init(a: std.mem.Allocator, n: usize) !Ring {
    return .{ .allocator = a, .jobs = try a.alloc(Job, @max(32, n * 4)) };
}
pub fn submit(r: *Ring, id: u32, scope: []const u8, dir: usize, index: u32, recorder: Recorder) !*Job {
    const pos = r.submitted.load(.monotonic);
    if (pos -% r.taken >= r.jobs.len) return error.RecordingQueueFull;
    const job = &r.jobs[pos % r.jobs.len];
    job.* = .{ .id = id, .len = scope.len, .direction = dir, .index = index, .recorder = recorder };
    @memcpy(job.scope[0..scope.len], scope);
    r.submitted.store(pos +% 1, .release);
    return job;
}
pub fn poll(r: *Ring, budget: usize) void {
    for (0..budget) |_| {
        const pos = r.completed.load(.monotonic);
        if (pos == r.submitted.load(.acquire)) break;
        const job = &r.jobs[pos % r.jobs.len];
        job.result = job.recorder.flush(r.allocator);
        job.recorder.deinit(r.allocator);
        r.completed.store(pos +% 1, .release);
    }
}
pub fn take(r: *Ring) ?*Job {
    if (r.taken == r.completed.load(.acquire)) return null;
    const job = &r.jobs[r.taken % r.jobs.len];
    r.taken +%= 1;
    return job;
}
pub fn deinit(r: *Ring) void {
    r.poll(r.jobs.len);
    while (r.take()) |job| if (job.result) |bytes| {
        r.allocator.free(bytes);
    } else |_| {};
    r.allocator.free(r.jobs);
}
