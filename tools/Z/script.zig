const std = @import("std");
const Ast = @import("root.zig").Ast;
const Node = Ast.Node.Index;
const Writer = std.Io.Writer;

pub const Kind = enum { staticLib, sharedLib, executable, tests };
pub const Job = struct {
    kind: Kind,
    name: []const u8,
    source: []const u8,
    libc: bool,
};

const Type = enum { string, boolean };
const Scope = std.StringHashMap(Type);

fn expression(tree: Ast, node: Node, scope: *const Scope, out: *Writer) !Type {
    const text = tree.getNodeSource(node);
    switch (tree.nodeTag(node)) {
        .string_literal => {
            const value = try std.zig.string_literal.parseAlloc(scope.allocator, text);
            try std.json.Stringify.value(value, .{}, out);
            return .string;
        },
        .identifier => {
            if (std.mem.eql(u8, text, "true") or std.mem.eql(u8, text, "false")) {
                try out.writeAll(text);
                return .boolean;
            }
            const ty = scope.get(text) orelse return error.UnknownBuildConstant;
            try out.print("z_{s}", .{text});
            return ty;
        },
        .array_cat => {
            const pair = tree.nodeData(node).node_and_node;
            if (try expression(tree, pair[0], scope, out) != .string) return error.ExpectedString;
            try out.writeAll(" + ");
            if (try expression(tree, pair[1], scope, out) != .string) return error.ExpectedString;
            return .string;
        },
        else => return error.UnsupportedBuildExpression,
    }
}

/// Compile the initial Script Z build subset to zRun source.
pub fn emit(gpa: std.mem.Allocator, tree: Ast) ![]const u8 {
    const decls = tree.rootDecls();
    if (decls.len != 1 or tree.nodeTag(decls[0]) != .fn_decl) return error.ExpectedBuildFunction;
    const parts = tree.nodeData(decls[0]).node_and_node;
    const first = tree.firstToken(decls[0]);
    for ([_][]const u8{ "fn", "build", "(", ")", "void", "{" }, 0..) |word, i| {
        if (!std.mem.eql(u8, tree.tokenSlice(first + @as(u32, @intCast(i))), word))
            return error.ExpectedBuildFunction;
    }
    var js: Writer.Allocating = .init(gpa);
    const out = &js.writer;
    var scope = Scope.init(gpa);
    try out.writeAll("const plan = [];\n");
    var block: [2]Node = undefined;
    for (tree.blockStatements(&block, parts[1]) orelse return error.ExpectedBlock) |stmt| {
        if (tree.fullVarDecl(stmt)) |decl| {
            const token = decl.ast.mut_token;
            if (tree.tokenTag(token) != .keyword_const or decl.ast.type_node.unwrap() != null)
                return error.ExpectedInferredConst;
            const name = tree.tokenSlice(token + 1);
            if (name[0] == '@' or scope.contains(name)) return error.InvalidBuildConstant;
            try out.print("const z_{s} = ", .{name});
            const ty = try expression(tree, decl.ast.init_node.unwrap() orelse return error.MissingValue, &scope, out);
            try scope.put(name, ty);
            try out.writeAll(";\n");
            continue;
        }
        var buf: [1]Node = undefined;
        const call = tree.fullCall(&buf, stmt) orelse return error.ExpectedBuildCall;
        const op = tree.getNodeSource(call.ast.fn_expr);
        const kind = std.meta.stringToEnum(Kind, op) orelse return error.UnknownBuildOperation;
        if (call.ast.params.len != 3) return error.ExpectedNameSourceLibc;
        try out.print("plan.push({{kind:'{s}',name:", .{@tagName(kind)});
        if (try expression(tree, call.ast.params[0], &scope, out) != .string) return error.ExpectedString;
        try out.writeAll(",source:");
        if (try expression(tree, call.ast.params[1], &scope, out) != .string) return error.ExpectedString;
        try out.writeAll(",libc:");
        if (try expression(tree, call.ast.params[2], &scope, out) != .boolean) return error.ExpectedBoolean;
        try out.writeAll("});\n");
    }
    try out.writeAll("print(JSON.stringify(plan));\n");
    return js.written();
}

test "build calls require a boolean libc flag" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const tree = try Ast.parse(gpa,
        \\fn build() void { tests("unit", "src/unit.zig", "true"); }
    , .{});
    try std.testing.expectError(error.ExpectedBoolean, emit(gpa, tree));
}

test "build calls reject unknown constants" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const tree = try Ast.parse(gpa,
        \\fn build() void { staticLib("demo", src, false); }
    , .{});
    try std.testing.expectError(error.UnknownBuildConstant, emit(gpa, tree));
}
