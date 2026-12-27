//! ZIR to AIR for a single straight-line u64 function.
const std = @import("std");
const Zir = @import("../Zir.zig");
const Air = @import("Air.zig");
const Type = @import("Type.zig");
const Sema = @This();
const Ref = Air.Inst.Ref;

arena: std.mem.Allocator,
code: Zir,
air: Air = .{},
refs: []Ref,

pub fn analyzeFnBody(arena: std.mem.Allocator, code: Zir) !Air {
    if (code.hasCompileErrors()) return error.AnalysisFail;
    var sema: Sema = .{ .arena = arena, .code = code, .refs = try arena.alloc(Ref, code.instructions.len) };
    @memset(sema.refs, .none);
    var function: ?Zir.Inst.Index = null;
    for (code.instructions.items(.tag), 0..) |tag, i| {
        if (tag != .func) continue;
        if (function != null) return error.ExpectedFunction;
        function = @fromBackingInt(@intCast(i));
    }
    const info = code.getFnInfo(function orelse return error.ExpectedFunction);
    if (info.ret_ty_ref != .u64_type or info.total_params_len != 2) return error.Signature;
    for (info.param_body) |index| {
        const inst = code.instructions.get(@backingInt(index));
        if (inst.tag == .func or inst.tag == .break_inline) continue;
        if (inst.tag != .param) return error.Signature;
        const param = code.extraData(Zir.Inst.Param, inst.data.pl_tok.payload_index);
        if (param.data.type.body_len != 1) return error.Signature;
        const ty = code.instructions.get(code.extra[param.end]);
        if (ty.tag != .break_inline or ty.data.@"break".operand != .u64_type) return error.Signature;
        sema.refs[@backingInt(index)] = try sema.air.add(arena, .{ .tag = .arg, .ty = .u64_type });
    }
    for (info.body, 0..) |index, pos| {
        const inst = code.instructions.get(@backingInt(index));
        sema.refs[@backingInt(index)] = switch (inst.tag) {
            .dbg_stmt, .dbg_var_val, .dbg_var_ptr, .validate_const, .restore_err_ret_index_unconditional, .restore_err_ret_index_fn_entry => continue,
            // Local addresses never escape this block. Each store updates the
            // current AIR reference, while prior loads retain the old value.
            .alloc_mut => {
                if (inst.data.un_node.operand != .u64_type) return error.TypeMismatch;
                continue;
            },
            .alloc_inferred_mut => continue,
            .store_node, .store_to_inferred_ptr => {
                const bin = code.extraData(Zir.Inst.Bin, inst.data.pl_node.payload_index).data;
                const dest = try sema.localSlot(bin.lhs);
                const value = try sema.resolveInst(bin.rhs);
                if (!sema.air.typeOf(value).eql(.u64_type)) return error.TypeMismatch;
                dest.* = value;
                continue;
            },
            .load, .resolve_inferred_alloc => blk: {
                const value = (try sema.localSlot(inst.data.un_node.operand)).*;
                if (value == .none) return error.Uninitialized;
                break :blk value;
            },
            .typeof => .fromType(sema.air.typeOf(try sema.resolveInst(inst.data.un_node.operand))),
            .as_node => blk: {
                const extra = code.extraData(Zir.Inst.As, inst.data.pl_node.payload_index).data;
                const ty = if (extra.dest_type == .u64_type) Ref.u64_type else try sema.resolveInst(extra.dest_type);
                const value = try sema.resolveInst(extra.operand);
                if (ty != .u64_type or !sema.air.typeOf(value).eql(.u64_type)) return error.TypeMismatch;
                break :blk value;
            },
            .int => try sema.intRef(inst.data.int),
            .addwrap, .subwrap, .mulwrap => try sema.zirArithmetic(index, inst.tag),
            .ret_node => {
                if (pos + 1 != info.body.len) return error.ExpectedReturn;
                const operand = try sema.resolveInst(inst.data.un_node.operand);
                if (!sema.air.typeOf(operand).eql(.u64_type)) return error.TypeMismatch;
                _ = try sema.air.add(arena, .{ .tag = .ret, .ty = .u64_type, .operands = .{ operand, .none } });
                return sema.air;
            },
            else => return error.UnsupportedExpression,
        };
    }
    return error.ExpectedReturn;
}

fn intRef(sema: *Sema, n: u64) !Ref {
    return .fromValue(try sema.air.pool.intern(sema.arena, .{ .ty = Type.u64_type.toIntern(), .int = n }));
}

fn resolveInst(sema: *Sema, ref: Zir.Inst.Ref) !Ref {
    switch (ref) {
        .zero => return sema.intRef(0),
        .one => return sema.intRef(1),
        else => {
            const idx = ref.toIndexAllowNone() orelse return error.UnsupportedExpression;
            const result = sema.refs[@backingInt(idx)];
            if (result == .none) return error.UnsupportedExpression;
            return result;
        },
    }
}

fn zirArithmetic(sema: *Sema, inst: Zir.Inst.Index, tag: Zir.Inst.Tag) !Ref {
    const data = sema.code.instructions.items(.data)[@backingInt(inst)].pl_node;
    const extra = sema.code.extraData(Zir.Inst.Bin, data.payload_index).data;
    const lhs = try sema.resolveInst(extra.lhs);
    const rhs = try sema.resolveInst(extra.rhs);
    const ty = sema.air.typeOf(lhs);
    if (!ty.eql(.u64_type) or !ty.eql(sema.air.typeOf(rhs))) return error.TypeMismatch;
    if (lhs.toInterned()) |l| {
        if (rhs.toInterned()) |r| {
            const a = sema.air.pool.get(l).int;
            const b = sema.air.pool.get(r).int;
            return sema.intRef(switch (tag) {
                .addwrap => a +% b,
                .subwrap => a -% b,
                .mulwrap => a *% b,
                else => unreachable,
            });
        }
    }
    return sema.air.add(sema.arena, .{
        .tag = switch (tag) {
            .addwrap => .add_wrap,
            .subwrap => .sub_wrap,
            .mulwrap => .mul_wrap,
            else => unreachable,
        },
        .ty = ty,
        .operands = .{ lhs, rhs },
    });
}

fn localSlot(sema: *Sema, ptr: Zir.Inst.Ref) !*Ref {
    const idx = @backingInt(ptr.toIndexAllowNone() orelse return error.Immutable);
    switch (sema.code.instructions.items(.tag)[idx]) {
        .alloc_mut, .alloc_inferred_mut, .resolve_inferred_alloc => return &sema.refs[idx],
        else => return error.Immutable,
    }
}
