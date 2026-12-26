//! A bounded u64 expression compiler. All storage belongs to the caller.
const std = @import("std");
const Ast = @import("Ast.zig");
const Node = Ast.Node.Index;
const Str = []const u8;

pub const Target = enum(usize) { x86_64 = 0, aarch64 = 1, riscv64 = 2 };
const Op = @import("codegen/ir.zig").Op;
const Sema = @import("Sema.zig");

fn isU64(tree: Ast, node: Node) bool {
    return tree.nodeTag(node) == .identifier and std.mem.eql(u8, tree.getNodeSource(node), "u64");
}

fn validate(tree: Ast) !void {
    if (tree.errors.len != 0) return error.Syntax;
    const decls = tree.rootDecls();
    if (decls.len != 1 or tree.nodeTag(decls[0]) != .fn_decl) return error.ExpectedFunction;
    var buf: [1]Node = undefined;
    const f = tree.fullFnProto(&buf, decls[0]) orelse return error.ExpectedFunction;
    if (f.name_token == null or f.extern_export_inline_token != null or
        f.ast.callconv_expr != .none or f.ast.align_expr != .none or
        f.ast.addrspace_expr != .none or f.ast.section_expr != .none or
        !isU64(tree, f.ast.return_type.unwrap() orelse return error.Signature)) return error.Signature;
    var names: [2]Str = undefined;
    var params = f.iterate(&tree);
    for (&names) |*name| {
        const p = params.next() orelse return error.Signature;
        if (p.comptime_noalias != null or !isU64(tree, p.type_expr orelse return error.Signature))
            return error.Signature;
        name.* = tree.tokenSlice(p.name_token orelse return error.Signature);
        if (std.mem.eql(u8, name.*, "_")) return error.Signature;
    }
    if (params.next() != null or std.mem.eql(u8, names[0], names[1])) return error.Signature;
    var block: [2]Node = undefined;
    const body = tree.nodeData(decls[0]).node_and_node[1];
    const stmts = tree.blockStatements(&block, body) orelse return error.ExpectedReturn;
    if (stmts.len == 0) return error.ExpectedReturn;
    for (stmts[0 .. stmts.len - 1]) |stmt| {
        const decl = tree.fullVarDecl(stmt) orelse return error.UnsupportedStatement;
        if (tree.tokenTag(decl.ast.mut_token) != .keyword_const or
            decl.ast.type_node != .none or decl.ast.align_node != .none or
            decl.ast.addrspace_node != .none or decl.ast.section_node != .none or
            decl.comptime_token != null) return error.UnsupportedStatement;
        try checkExpr(tree, decl.ast.init_node.unwrap() orelse return error.UnsupportedStatement, 0);
    }
    const last = stmts[stmts.len - 1];
    if (tree.nodeTag(last) != .@"return") return error.ExpectedReturn;
    try checkExpr(tree, tree.nodeData(last).opt_node.unwrap() orelse return error.ExpectedReturn, 0);
}

// Bound recursive lowering before entering AstGen.
fn checkExpr(tree: Ast, node: Node, depth: usize) !void {
    if (depth >= 64) return error.TooDeep;
    switch (tree.nodeTag(node)) {
        .identifier, .number_literal => {},
        .grouped_expression => try checkExpr(tree, tree.nodeData(node).node_and_token[0], depth + 1),
        .add_wrap, .sub_wrap, .mul_wrap => {
            inline for (tree.nodeData(node).node_and_node) |child| try checkExpr(tree, child, depth + 1);
        },
        else => return error.UnsupportedExpression,
    }
}

// The accumulator holds the newest value. Stack slots hold pending left operands.
fn generate(comptime backend: type, program: []const Op, dest: []u8) !usize {
    var w = std.Io.Writer.fixed(dest);
    var live: usize = 0;
    for (program) |op| switch (op) {
        .first, .second, .literal, .slot => {
            if (live != 0) try backend.push(&w);
            try backend.load(&w, op);
            live += 1;
        },
        .add_wrap, .sub_wrap, .mul_wrap => {
            try backend.combine(&w, op);
            live -= 1;
        },
    };
    while (live > 1) : (live -= 1) try backend.drop(&w);
    try backend.finish(&w);
    return w.end;
}

pub fn compile(source: [:0]const u8, scratch: []u8, output: []u8) !usize {
    return compileFor(.x86_64, source, scratch, output);
}

pub fn compileFor(target: Target, source: [:0]const u8, scratch: []u8, output: []u8) !usize {
    if (@import("builtin").cpu.arch != .x86_64) @compileError("expected an x86-64 compiler host");
    if (source.len > 4096 or std.mem.indexOfScalar(u8, source, 0) != null) return error.InvalidSource;
    var pool = std.heap.FixedBufferAllocator.init(scratch);
    const tree = try Ast.parse(pool.allocator(), source, .{});
    try validate(tree);
    var zir = try @import("AstGen.zig").generate(pool.allocator(), tree);
    defer zir.deinit(pool.allocator());
    const air = try Sema.analyzeFnBody(pool.allocator(), zir);
    const program = try @import("codegen/ir.zig").lower(pool.allocator(), air);
    return switch (target) {
        .x86_64 => generate(@import("codegen/x86_64/emit.zig"), program, output),
        .aarch64 => generate(@import("codegen/aarch64/emit.zig"), program, output),
        .riscv64 => generate(@import("codegen/riscv64/emit.zig"), program, output),
    };
}

test "identity returns the first argument" {
    var scratch: [65536]u8 = undefined;
    var code: [64]u8 = undefined;
    const len = try compile("fn first(a: u64, b: u64) u64 { return a; }", &scratch, &code);
    try std.testing.expectEqualSlices(u8, &.{ 0x48, 0x89, 0xf8, 0xc3 }, code[0..len]);
}

test "reject invalid programs and respect memory limits" {
    var mem: [65536]u8 = undefined;
    var out: [64]u8 = undefined;
    const good = "fn f(x: u64, y: u64) u64 { return x +% y; }";
    try std.testing.expectError(error.Signature, compile("fn f(a: u32, b: u64) u64 { return a; }", &mem, &out));
    try std.testing.expectError(error.AnalysisFail, compile("fn f(a: u64, b: u64) u64 { return z; }", &mem, &out));
    try std.testing.expectError(error.UnsupportedExpression, compile("fn f(a: u64, b: u64) u64 { return a + b; }", &mem, &out));
    try std.testing.expectError(error.OutOfMemory, compile(good, mem[0..1], &out));
    try std.testing.expectError(error.WriteFailed, compile(good, &mem, out[0..1]));
}

test "little-endian return instructions and bounded output on RISC targets" {
    var scratch: [65536]u8 = undefined;
    var code: [64]u8 = undefined;
    const source = "fn f(x: u64, y: u64) u64 { return x *% y; }";
    inline for (.{ Target.aarch64, Target.riscv64 }, .{ "\xc0\x03\x5f\xd6", "\x67\x80\x00\x00" }) |target, ret| {
        const len = try compileFor(target, source, &scratch, &code);
        try std.testing.expectEqualSlices(u8, ret, code[len - 4 .. len]);
        try std.testing.expectError(error.WriteFailed, compileFor(target, source, &scratch, code[0 .. len - 1]));
    }
}
