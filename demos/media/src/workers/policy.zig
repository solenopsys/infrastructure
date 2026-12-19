const std = @import("std");
const zrun = @import("zrun");
const mail = @import("mail.zig");
const Policy = @This();
pub const bytecode = @embedFile("policy.zbc");

arena: std.heap.ArenaAllocator,
program: zrun.vm.FunctionBytecode,
pub fn init(a: std.mem.Allocator, script: []const u8) !Policy {
    var arena = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    const code = try arena.allocator().dupe(u8, script);
    const program = try zrun.artifact.load(arena.allocator(), code);
    return .{ .arena = arena, .program = program };
}
pub fn deinit(p: *Policy) void {
    p.arena.deinit();
}
fn decide(p: *Policy, a: std.mem.Allocator, item: *mail.Item) !mail.Tag {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    if (item.msg.tag == .transfer) {
        const events = @import("../providers/events.zig");
        if (try events.parseHumanTransfer(arena.allocator(), item.second()) == null) return .ignore;
    }
    const input = item.first();
    var buf: [64]u8 = undefined;
    var output = std.Io.Writer.fixed(&buf);
    var diag: [256]u8 = undefined;
    var errors = std.Io.Writer.fixed(&diag);
    var remaining: usize = 50000;
    if (try zrun.execution.executeWithOptions(arena.allocator(), p.program, &output, &errors, .{ .host_json = input, .instruction_budget = &remaining })) return error.PolicyException;
    const name = std.mem.trim(u8, output.buffered(), " \r\n\t");
    const tag = std.meta.stringToEnum(mail.Tag, name) orelse return error.InvalidDecision;
    switch (tag) {
        .ai => if (!item.msg.ai or item.msg.tag == .transfer) return error.InvalidDecision,
        .human => if (!item.msg.transfer) return error.MissingTrunk,
        .reject, .ignore => {},
        else => return error.InvalidDecision,
    }
    return tag;
}
pub fn poll(p: *Policy, l: *mail.Links, budget: usize) void {
    for (0..budget) |_| {
        const item = l.to_policy.peek() orelse break;
        if (!l.active(item.msg.key)) {
            l.to_policy.release();
            continue;
        }
        var reply = mail.Message{ .key = item.msg.key, .tag = .failure, .transfer = item.msg.tag == .transfer };
        reply.tag = p.decide(l.to_policy.allocator, item) catch |err| blk: {
            reply.err = err;
            break :blk .failure;
        };
        if (reply.tag != .ignore or !reply.transfer) l.from_policy.send(reply, "", "") catch break;
        l.to_policy.release();
    }
}
