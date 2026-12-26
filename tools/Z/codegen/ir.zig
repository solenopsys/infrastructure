//! Schedule AIR as postfix operations. Materialize shared results only once.
const std = @import("std");
const Air = @import("../Air.zig");
const Schedule = @This();

pub const Op = union(enum) { first, second, literal: u64, slot: u8, add_wrap, sub_wrap, mul_wrap };
arena: std.mem.Allocator,
air: Air,
ops: std.ArrayList(Op) = .empty,
slots: []?usize,
height: usize = 0,

pub fn lower(arena: std.mem.Allocator, air: Air) ![]const Op {
    const live = try Air.Liveness.analyze(arena, air);
    const n = air.instructions.items.len;
    const shared = try arena.alloc(bool, n);
    @memset(shared, false);
    for (air.instructions.items, 0..) |inst, i| {
        const idx: Air.Inst.Index = @fromBackingInt(@intCast(i));
        if (live.isUnused(idx)) continue;
        for (inst.operands, 0..) |ref, operand| {
            const dep = ref.toIndexAllowNone() orelse continue;
            if (!live.operandDies(idx, @intCast(operand))) shared[@backingInt(dep)] = true;
        }
    }
    var s: Schedule = .{ .arena = arena, .air = air, .slots = try arena.alloc(?usize, n) };
    @memset(s.slots, null);
    for (air.instructions.items, 0..) |inst, i| {
        if (inst.tag == .ret) {
            try s.visit(inst.operands[0], 0);
            return s.ops.items;
        }
        if (!shared[i] or inst.tag == .arg) continue;
        const idx: Air.Inst.Index = @fromBackingInt(@intCast(i));
        try s.visit(idx.toRef(), 0);
        s.slots[i] = s.height - 1;
    }
    return error.ExpectedReturn;
}

fn visit(s: *Schedule, ref: Air.Inst.Ref, depth: usize) !void {
    if (depth >= 64) return error.TooDeep;
    if (ref.toInterned()) |id| {
        try s.ops.append(s.arena, .{ .literal = s.air.pool.get(id).int });
        s.height += 1;
        return;
    }
    const i = @backingInt(ref.toIndex().?);
    const inst = s.air.instructions.items[i];
    if (s.slots[i]) |slot| {
        // The shortest load displacement is RV64's signed 12-bit byte offset.
        const offset = s.height - slot - 1;
        if (offset >= 128) return error.TooManySlots;
        try s.ops.append(s.arena, .{ .slot = @intCast(offset) });
        s.height += 1;
    } else if (inst.tag == .arg) {
        try s.ops.append(s.arena, if (i == 0) .first else .second);
        s.height += 1;
    } else {
        for (inst.operands) |operand| try s.visit(operand, depth + 1);
        try s.ops.append(s.arena, switch (inst.tag) {
            .add_wrap => .add_wrap,
            .sub_wrap => .sub_wrap,
            .mul_wrap => .mul_wrap,
            else => unreachable,
        });
        s.height -= 1;
    }
}
