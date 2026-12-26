//! A bounded u64 expression compiler. All storage belongs to the caller.
const std = @import("std");
const Ast = @import("Ast.zig");
const Node = Ast.Node.Index;
const Str = []const u8;

pub const Target = enum(usize) { x86_64 = 0, aarch64 = 1, riscv64 = 2 };
const Op = @import("codegen/ir.zig").Op;
const Program = std.ArrayList(Op);

fn isU64(tree: Ast, node: Node) bool {
    return tree.nodeTag(node) == .identifier and std.mem.eql(u8, tree.getNodeSource(node), "u64");
}

fn analyze(tree: Ast, arena: std.mem.Allocator) ![]const Op {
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
    if (stmts.len != 1 or tree.nodeTag(stmts[0]) != .@"return") return error.ExpectedReturn;
    const expr = tree.nodeData(stmts[0]).opt_node.unwrap() orelse return error.ExpectedReturn;
    var code: Program = .empty;
    try lower(tree, expr, names, 0, &code, arena);
    return code.items;
}

fn lower(tree: Ast, node: Node, names: [2]Str, depth: usize, code: *Program, arena: std.mem.Allocator) !void {
    if (depth >= 64) return error.TooDeep;
    const tag = tree.nodeTag(node);
    const op: Op = switch (tag) {
        .identifier => blk: {
            const name = tree.getNodeSource(node);
            if (std.mem.eql(u8, name, names[0])) break :blk .first;
            if (std.mem.eql(u8, name, names[1])) break :blk .second;
            return error.UnknownName;
        },
        .number_literal => .{ .literal = std.fmt.parseInt(u64, tree.getNodeSource(node), 0) catch return error.InvalidLiteral },
        .grouped_expression => return lower(tree, tree.nodeData(node).node_and_token[0], names, depth + 1, code, arena),
        .add_wrap, .sub_wrap, .mul_wrap => blk: {
            inline for (tree.nodeData(node).node_and_node) |child| try lower(tree, child, names, depth + 1, code, arena);
            break :blk switch (tag) {
                .add_wrap => .add_wrap,
                .sub_wrap => .sub_wrap,
                .mul_wrap => .mul_wrap,
                else => unreachable,
            };
        },
        else => return error.UnsupportedExpression,
    };
    try code.append(arena, op);
}

// The accumulator holds the newest value. Stack slots hold pending left operands.
fn generate(comptime backend: type, program: []const Op, dest: []u8) !usize {
    var w = std.Io.Writer.fixed(dest);
    var live: usize = 0;
    for (program) |op| switch (op) {
        .first, .second, .literal => {
            if (live != 0) try backend.push(&w);
            try backend.load(&w, op);
            live += 1;
        },
        .add_wrap, .sub_wrap, .mul_wrap => {
            try backend.combine(&w, op);
            live -= 1;
        },
    };
    std.debug.assert(live == 1);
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
    const program = try analyze(tree, pool.allocator());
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
    try std.testing.expectError(error.UnknownName, compile("fn f(a: u64, b: u64) u64 { return z; }", &mem, &out));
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
