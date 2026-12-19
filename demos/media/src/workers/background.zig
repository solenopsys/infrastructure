// Optional hosted executor. The caller drives the SIP Owner and NetworkBus.
const std = @import("std");
const Routine = @import("../routine.zig");
const Executor = @import("executor.zig");
const Background = @This();
io: std.Io,
allocator: std.mem.Allocator,
group: std.Io.Group = .init,
workers: []Executor,

pub fn start(b: *Background, io: std.Io, app: anytype) !void {
    const a = app.gateway.cfg.allocator;
    const roles = [_]Routine.Role{ .webrtc, .policy, .llm, .recording };
    b.* = .{ .io = io, .allocator = a, .workers = try a.alloc(Executor, roles.len) };
    errdefer b.stop();
    for (b.workers, roles) |*worker, role| {
        try worker.init(app, role, app.handlers[@backingInt(role)].endpoint);
        try b.group.concurrent(io, run, .{ io, worker });
    }
}
pub fn clock(io: std.Io) @import("../gateway.zig").Clock {
    return .{ .ms = std.Io.Clock.awake.now(io).toMilliseconds(), .unix_us = std.Io.Clock.real.now(io).toMicroseconds() };
}
fn run(io: std.Io, worker: *Executor) std.Io.Cancelable!void {
    while (true) {
        worker.step(clock(io)) catch {
            worker.failed.store(true, .release);
            return;
        };
        try io.sleep(.fromMilliseconds(if (worker.role == .webrtc) 1 else 2), .awake);
    }
}
pub fn failure(b: *const Background) ?Routine.Role {
    for (b.workers) |*worker| if (worker.failed.load(.acquire)) return worker.role;
    return null;
}
pub fn stop(b: *Background) void {
    b.group.cancel(b.io);
    b.allocator.free(b.workers);
    b.* = undefined;
}
