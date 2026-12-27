//! Backwards liveness for a single AIR block. Four bits per instruction.
const std = @import("std");
const assert = std.debug.assert;
const Log2Int = std.math.Log2Int;
const Air = @import("../Air.zig");
const Liveness = @This();
tomb_bits: []usize,

pub const bpi = 4;
pub const Bpi = @Int(.unsigned, bpi);
pub const OperandInt = std.math.Log2Int(Bpi);
pub fn getTombBits(l: Liveness, inst: Air.Inst.Index) Bpi {
    const usize_index = (@backingInt(inst) * bpi) / @bitSizeOf(usize);
    return @as(Bpi, @truncate(l.tomb_bits[usize_index] >>
        @as(Log2Int(usize), @intCast((@backingInt(inst) % (@bitSizeOf(usize) / bpi)) * bpi))));
}

pub fn isUnused(l: Liveness, inst: Air.Inst.Index) bool {
    const usize_index = (@backingInt(inst) * bpi) / @bitSizeOf(usize);
    const mask = @as(usize, 1) <<
        @as(Log2Int(usize), @intCast((@backingInt(inst) % (@bitSizeOf(usize) / bpi)) * bpi + (bpi - 1)));
    return (l.tomb_bits[usize_index] & mask) != 0;
}

pub fn operandDies(l: Liveness, inst: Air.Inst.Index, operand: OperandInt) bool {
    assert(operand < bpi - 1);
    const usize_index = (@backingInt(inst) * bpi) / @bitSizeOf(usize);
    const mask = @as(usize, 1) <<
        @as(Log2Int(usize), @intCast((@backingInt(inst) % (@bitSizeOf(usize) / bpi)) * bpi + operand));
    return (l.tomb_bits[usize_index] & mask) != 0;
}

pub fn analyze(arena: std.mem.Allocator, air: Air) !Liveness {
    const n = air.instructions.items.len;
    const per_word = @bitSizeOf(usize) / bpi;
    const bits = try arena.alloc(usize, (n + per_word - 1) / per_word);
    @memset(bits, 0);
    const live = try arena.alloc(bool, n);
    @memset(live, false);
    var i = n;
    while (i != 0) {
        i -= 1;
        const inst = air.instructions.items[i];
        var tomb: Bpi = 0;
        if (!live[i] and inst.tag != .ret) {
            tomb = 1 << (bpi - 1);
        } else {
            for (inst.operands, 0..) |ref, operand| {
                const idx = @backingInt(ref.toIndexAllowNone() orelse continue);
                if (!live[idx]) tomb |= @as(Bpi, 1) << @intCast(operand);
                live[idx] = true;
            }
        }
        bits[i / per_word] |= @as(usize, tomb) << @intCast(i % per_word * bpi);
    }
    return .{ .tomb_bits = bits };
}
