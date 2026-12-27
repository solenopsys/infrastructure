//! RV64IM, standard integer calling convention.
const Writer = @import("std").Io.Writer;
const enc = @import("encoding.zig");
const Mnemonic = @import("mnem.zig").Mnemonic;
const Reg = @import("bits.zig").Register;
const Op = @import("../ir.zig").Op;

fn put(w: *Writer, m: Mnemonic, a: Reg, b: Reg, c: enc.Instruction.Operand) !void {
    const inst = enc.Instruction.fromLir(enc.Lir.fromMnem(m), &.{ .{ .reg = a }, .{ .reg = b }, c });
    try inst.encode(w);
}

pub fn push(w: *Writer) !void {
    try put(w, .addi, .sp, .sp, .{ .imm = .s(-16) });
    try put(w, .sd, .sp, .t0, .{ .imm = .s(0) });
}

// Eleven bits keep each addend positive in a sign-extended 12-bit immediate.
fn literal(w: *Writer, n: u64) Writer.Error!void {
    if (n < 2048) return put(w, .addi, .t0, .zero, .{ .imm = .u(n) });
    try literal(w, n >> 11);
    try put(w, .slli, .t0, .t0, .{ .imm = .u(11) });
    if (n & 2047 != 0) try put(w, .addi, .t0, .t0, .{ .imm = .u(n & 2047) });
}

pub fn load(w: *Writer, op: Op) !void {
    switch (op) {
        .first, .second => try put(w, .addi, .t0, if (op == .first) .a0 else .a1, .{ .imm = .s(0) }),
        .slot => |n| try put(w, .ld, .t0, .sp, .{ .imm = .u(@as(u64, n) * 16) }),
        .literal => |n| try literal(w, n),
        else => unreachable,
    }
}

pub fn combine(w: *Writer, op: Op) !void {
    try put(w, .ld, .t1, .sp, .{ .imm = .s(0) });
    try put(w, .addi, .sp, .sp, .{ .imm = .s(16) });
    try put(w, switch (op) {
        .add_wrap => .add,
        .sub_wrap => .sub,
        .mul_wrap => .mul,
        else => unreachable,
    }, .t0, .t1, .{ .reg = .t0 });
}

pub fn drop(w: *Writer) !void {
    try put(w, .addi, .sp, .sp, .{ .imm = .s(16) });
}

pub fn finish(w: *Writer) !void {
    try put(w, .addi, .a0, .t0, .{ .imm = .s(0) });
    try put(w, .jalr, .zero, .ra, .{ .imm = .s(0) });
}
