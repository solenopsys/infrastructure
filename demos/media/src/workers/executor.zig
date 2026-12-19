// Private Revolution Owner per reactor. Only step() touches its RouterBus.
// The timer and worker share a set, and exchange a single reusable block.
const std = @import("std");
const rt = @import("rutineset");
const Routine = @import("../routine.zig");
const Clock = @import("../gateway.zig").Clock;
const Executor = @This();

owner: rt.Runtime,
role: Routine.Role,
timer: rt.Context,
target: rt.Endpoint,
block: [16]u8 = undefined,
pending: bool = false,
failed: std.atomic.Value(bool) = .init(false),

pub fn init(e: *Executor, app: anytype, role: Routine.Role, id: rt.SetId) !void {
    const i = @backingInt(role);
    const timer_id = app.routines[i].timer;
    const worker = app.handlers[i];
    e.* = .{ .owner = undefined, .role = role, .timer = undefined, .target = worker.endpoint };
    const members = [_]rt.Routine{ worker, .{ .endpoint = timer_id, .handle = ack, .user_data = e } };
    try e.owner.init(&.{.{ .id = id, .routines = &members, .autostart = true }}, .trusted, e);
    e.timer = .{ .runtime = &e.owner, .routine = e.owner.findRoutine(timer_id).? };
    try e.timer.registerBlock(1, &e.block);
}
fn ack(ctx: rt.Context, m: rt.Message) rt.Error!void {
    const e = ctx.data(Executor);
    if (m.source != e.target or m.kind != @backingInt(Routine.Kind.complete) or m.block_id != 1 or m.flags & rt.delivery_error != 0 or m.status != 0) return error.InvalidConfiguration;
    e.pending = false;
}
pub fn step(e: *Executor, clock: Clock) !void {
    if (e.pending) return error.PendingTick;
    std.mem.writeInt(i64, e.block[0..8], clock.ms, .big);
    std.mem.writeInt(i64, e.block[8..16], clock.unix_us, .big);
    try e.timer.send(.{ .target = e.target, .kind = @backingInt(Routine.Kind.tick), .block_id = 1, .length = e.block.len });
    e.pending = true;
    _ = try e.owner.tickBatch(2);
    if (e.pending) return error.MissingTickReply;
}
