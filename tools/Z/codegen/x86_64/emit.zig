//! System V x86-64.
const std = @import("std");
const Instruction = @import("encoder.zig").Instruction;
const Op = @import("../ir.zig").Op;
const Writer = std.Io.Writer;
const ax: Instruction.Operand = .{ .reg = .rax };
const cx: Instruction.Operand = .{ .reg = .rcx };

fn emit(w: *Writer, mnemonic: Instruction.Mnemonic, ops: []const Instruction.Operand) !void {
    const inst = try Instruction.new(.none, mnemonic, ops, &@import("builtin").target);
    try inst.encode(w);
}

pub fn push(w: *Writer) !void {
    try emit(w, .push, &.{ax});
}

pub fn load(w: *Writer, op: Op) !void {
    const src: Instruction.Operand = switch (op) {
        .first => .{ .reg = .rdi },
        .second => .{ .reg = .rsi },
        .slot => |n| .{ .mem = Instruction.Memory.initSib(.qword, .{ .base = .{ .reg = .rsp }, .disp = @as(i32, n) * 8 }) },
        .literal => |n| .{ .imm = .u(n) },
        else => unreachable,
    };
    try emit(w, .mov, &.{ ax, src });
}

pub fn combine(w: *Writer, op: Op) !void {
    try emit(w, .mov, &.{ cx, ax });
    try emit(w, .pop, &.{ax});
    try emit(w, switch (op) {
        .add_wrap => .add,
        .sub_wrap => .sub,
        .mul_wrap => .imul,
        else => unreachable,
    }, &.{ ax, cx });
}

pub fn drop(w: *Writer) !void {
    try emit(w, .pop, &.{cx});
}

pub fn finish(w: *Writer) !void {
    try emit(w, .ret, &.{});
}
