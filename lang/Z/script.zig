const std = @import("std");
const Ast = @import("root.zig").Ast;
const Node = Ast.Node.Index;
const Writer = std.Io.Writer;

pub const Kind = enum { staticLib, sharedLib, executable, tests, routine, graph };
pub const Job = struct {
    kind: Kind,
    name: []const u8,
    source: []const u8 = "",
    libc: bool = false,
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

pub const Script = struct {
    package: ?Node = null,
    build: Node,
    native: ?[]const u8 = null,
};

fn initializer(tree: Ast, node: Node, name: []const u8) !Node {
    const decl = tree.fullVarDecl(node) orelse return error.ExpectedDeclaration;
    const tok = decl.ast.mut_token;
    if (tree.tokenTag(tok) != .keyword_const or !std.mem.eql(u8, tree.tokenSlice(tok + 1), name))
        return error.InvalidDeclaration;
    return decl.ast.init_node.unwrap() orelse error.MissingValue;
}

pub fn parse(tree: Ast) !Script {
    var decls = tree.rootDecls();
    var package: ?Node = null;
    var buf: [2]Node = undefined;
    if (decls.len > 0 and tree.fullVarDecl(decls[0]) != null) {
        package = try initializer(tree, decls[0], "package");
        _ = tree.fullStructInit(&buf, package.?) orelse return error.ExpectedPackageObject;
        decls = decls[1..];
    }
    if (decls.len == 0 or decls.len > 2 or tree.nodeTag(decls[0]) != .fn_decl)
        return error.ExpectedBuildFunction;
    var result: Script = .{ .package = package, .build = decls[0] };
    if (decls.len == 2) {
        const native = try initializer(tree, decls[1], "native");
        if (package == null or tree.fullContainerDecl(&buf, native) == null or
            tree.tokenTag(tree.firstToken(native)) != .keyword_struct) return error.ExpectedNativeGraph;
        const start = tree.tokenStart(tree.firstToken(native) + 1) + 1;
        result.native = tree.source[start..tree.tokenStart(tree.lastToken(native))];
    }
    return result;
}

pub fn literal(gpa: std.mem.Allocator, tree: Ast, node: Node, out: *Writer) !void {
    var buf: [2]Node = undefined;
    if (tree.fullStructInit(&buf, node)) |obj| {
        try out.writeByte('{');
        for (obj.ast.fields, 0..) |field, i| {
            if (i != 0) try out.writeByte(',');
            try std.json.Stringify.value(tree.tokenSlice(tree.firstToken(field) - 2), .{}, out);
            try out.writeByte(':');
            try literal(gpa, tree, field, out);
        }
        return out.writeByte('}');
    }
    if (tree.fullArrayInit(&buf, node)) |array| {
        try out.writeByte('[');
        for (array.ast.elements, 0..) |item, i| {
            if (i != 0) try out.writeByte(',');
            try literal(gpa, tree, item, out);
        }
        return out.writeByte(']');
    }
    const text = tree.getNodeSource(node);
    switch (tree.nodeTag(node)) {
        .string_literal => try std.json.Stringify.value(try std.zig.string_literal.parseAlloc(gpa, text), .{}, out),
        .enum_literal => try std.json.Stringify.value(tree.tokenSlice(tree.lastToken(node)), .{}, out),
        // Preserve all 64 bits of package fingerprints in zRun.
        .number_literal => try std.json.Stringify.value(text, .{}, out),
        .identifier => if (std.mem.eql(u8, text, "true") or std.mem.eql(u8, text, "false"))
            try out.writeAll(text)
        else
            return error.ExpectedLiteral,
        else => return error.ExpectedLiteral,
    }
}

/// Compile the initial Script Z build subset to zRun source.
pub fn emit(gpa: std.mem.Allocator, tree: Ast) ![]const u8 {
    const script = try parse(tree);
    const parts = tree.nodeData(script.build).node_and_node;
    const first = tree.firstToken(script.build);
    for ([_][]const u8{ "fn", "build", "(", ")", "void", "{" }, 0..) |word, i| {
        if (!std.mem.eql(u8, tree.tokenSlice(first + @as(u32, @intCast(i))), word))
            return error.ExpectedBuildFunction;
    }
    var js: Writer.Allocating = .init(gpa);
    const out = &js.writer;
    var scope = Scope.init(gpa);
    try out.writeAll("const metadata = ");
    if (script.package) |obj| try literal(gpa, tree, obj, out) else try out.writeAll("null");
    try out.writeAll(";\n");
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
        if (kind == .graph) {
            if (script.native == null or call.ast.params.len != 1) return error.ExpectedNativeGraph;
        } else if (kind == .routine) {
            if (call.ast.params.len != 2) return error.ExpectedNameSource;
        } else if (call.ast.params.len != 3) return error.ExpectedNameSourceLibc;
        try out.print("plan.push({{kind:'{s}',name:", .{@tagName(kind)});
        if (try expression(tree, call.ast.params[0], &scope, out) != .string) return error.ExpectedString;
        if (kind == .graph) {
            try out.writeAll("});\n");
            continue;
        }
        try out.writeAll(",source:");
        if (try expression(tree, call.ast.params[1], &scope, out) != .string) return error.ExpectedString;
        if (kind != .routine) {
            try out.writeAll(",libc:");
            if (try expression(tree, call.ast.params[2], &scope, out) != .boolean) return error.ExpectedBoolean;
        }
        try out.writeAll("});\n");
    }
    try out.writeAll("print(JSON.stringify({package:metadata,jobs:plan}));\n");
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

test "package data and the native graph have separate AST boundaries" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const tree = try Ast.parse(gpa,
        \\const package = .{
        \\    .name = .sample, .fingerprint = 0xfffefffefffefffe,
        \\    .dependencies = .{ .foo = .{ .path = "../foo", .lazy = true } },
        \\    .paths = .{ "build.sz", "src" },
        \\};
        \\fn build() void { graph("test"); }
        \\const native = struct { pub fn build() void {} };
    , .{});
    const info = try parse(tree);
    try std.testing.expectEqualStrings(" pub fn build() void {} ", info.native.?);
    const js = try emit(gpa, tree);
    try std.testing.expect(std.mem.indexOf(u8, js, "\"fingerprint\":\"0xfffefffefffefffe\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "\"foo\":{\"path\":\"../foo\",\"lazy\":true}") != null);
}

test "graph calls require native rules" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const tree = try Ast.parse(gpa, "fn build() void { graph(\"test\"); }", .{});
    try std.testing.expectError(error.ExpectedNativeGraph, emit(gpa, tree));
}
