const std = @import("std");
const ast_mod = @import("ast.zig");

const Ast = ast_mod.Ast;
const NodeIndex = ast_mod.NodeIndex;
const ExtraRange = ast_mod.ExtraRange;

/// Format the entire AST into a deterministic, human-readable S-expression tree.
pub fn dumpAlloc(allocator: std.mem.Allocator, tree: *const Ast) std.mem.Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try dumpNode(allocator, &out, tree, tree.rootNode(), 0);
    return out.toOwnedSlice(allocator);
}

fn appendIndent(allocator: std.mem.Allocator, out: *std.ArrayList(u8), depth: usize) !void {
    try out.appendNTimes(allocator, ' ', depth * 2);
}

fn appendFmt(allocator: std.mem.Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    var buf: [256]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, fmt, args) catch unreachable;
    try out.appendSlice(allocator, text);
}

fn dumpNode(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    tree: *const Ast,
    node: NodeIndex,
    depth: usize,
) std.mem.Allocator.Error!void {
    if (node.isNone()) return;
    const tag = tree.nodeTag(node);
    const tok = tree.nodeMainToken(node);
    const data = tree.nodeData(node);

    try appendIndent(allocator, out, depth);

    switch (tag) {
        .root => {
            try out.appendSlice(allocator, "(root\n");
            for (tree.rootDecls()) |decl| {
                try dumpNode(allocator, out, tree, decl, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .import_decl => {
            const extra = tree.extraData(ast_mod.ImportDeclExtra, data.lhs);
            try out.appendSlice(allocator, "(import from ");
            try out.appendSlice(allocator, tree.tokenSlice(@enumFromInt(data.rhs)));
            try out.appendSlice(allocator, " [");
            const items = tree.extraTokenSlice(extra.items_start, extra.items_len);
            for (items, 0..) |item, i| {
                if (i > 0) try out.appendSlice(allocator, ", ");
                try out.appendSlice(allocator, tree.tokenSlice(item));
            }
            try out.appendSlice(allocator, "])\n");
        },
        .type_decl => {
            const extra = tree.extraData(ast_mod.TypeDeclExtra, data.lhs);
            try out.appendSlice(allocator, if (extra.is_export != 0) "(export-type " else "(type ");
            try out.appendSlice(allocator, tree.tokenSlice(extra.name_token));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .fn_decl => {
            const extra = tree.extraData(ast_mod.FnDeclExtra, data.lhs);
            try out.appendSlice(allocator, if (extra.is_export != 0) "(export-fn " else "(fn ");
            try out.appendSlice(allocator, tree.tokenSlice(extra.name_token));
            try out.appendSlice(allocator, "\n");
            for (tree.extraNodeSlice(extra.params_start, extra.params_len)) |param| {
                try dumpNode(allocator, out, tree, param, depth + 1);
            }
            if (!extra.ret_type.isNone()) {
                try appendIndent(allocator, out, depth + 1);
                try out.appendSlice(allocator, "(returns\n");
                try dumpNode(allocator, out, tree, extra.ret_type, depth + 2);
                try appendIndent(allocator, out, depth + 1);
                try out.appendSlice(allocator, ")\n");
            }
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .param => {
            try out.appendSlice(allocator, "(param ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .type_ident => {
            try out.appendSlice(allocator, "(type-ident ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, ")\n");
        },
        .type_null => try out.appendSlice(allocator, "(type-null)\n"),
        .type_str_lit => {
            try out.appendSlice(allocator, "(type-str ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, ")\n");
        },
        .type_string => {
            try out.appendSlice(allocator, "(type-string\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .type_array => {
            try out.appendSlice(allocator, "(type-array\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .type_record => {
            try out.appendSlice(allocator, "(type-record\n");
            for (tree.extraNodeSlice(data.lhs, data.rhs)) |field| {
                try dumpNode(allocator, out, tree, field, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .type_field => {
            try out.appendSlice(allocator, "(field ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .type_union => {
            try out.appendSlice(allocator, "(type-union\n");
            for (tree.extraNodeSlice(data.lhs, data.rhs)) |variant| {
                try dumpNode(allocator, out, tree, variant, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .block => {
            try out.appendSlice(allocator, "(block\n");
            for (tree.extraNodeSlice(data.lhs, data.rhs)) |stmt| {
                try dumpNode(allocator, out, tree, stmt, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .var_decl => {
            const extra = tree.extraData(ast_mod.VarDeclExtra, data.lhs);
            try appendFmt(allocator, out, "({s} {s}\n", .{
                tree.tokenSlice(tok),
                tree.tokenSlice(extra.name_token),
            });
            if (!extra.type_node.isNone()) {
                try dumpNode(allocator, out, tree, extra.type_node, depth + 1);
            }
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .if_stmt => {
            const extra = tree.extraData(ast_mod.IfStmtExtra, data.rhs);
            try out.appendSlice(allocator, "(if\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try dumpNode(allocator, out, tree, extra.then_block, depth + 1);
            if (!extra.else_node.isNone()) {
                try dumpNode(allocator, out, tree, extra.else_node, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .match_stmt => {
            const range = tree.extraData(ExtraRange, data.rhs);
            try out.appendSlice(allocator, "(match\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            for (tree.extraNodeSlice(range.start, range.len)) |arm| {
                try dumpNode(allocator, out, tree, arm, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .match_arm => {
            try out.appendSlice(allocator, "(arm ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .for_range => {
            const extra = tree.extraData(ast_mod.ForRangeExtra, data.lhs);
            try out.appendSlice(allocator, "(for ");
            try out.appendSlice(allocator, tree.tokenSlice(extra.iter_token));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, extra.lo_expr, depth + 1);
            try dumpNode(allocator, out, tree, extra.hi_expr, depth + 1);
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .assign => {
            try appendFmt(allocator, out, "(assign {s}\n", .{tree.tokenSlice(tok)});
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .return_stmt => {
            const val: NodeIndex = @enumFromInt(data.lhs);
            if (val.isNone()) {
                try out.appendSlice(allocator, "(return)\n");
            } else {
                try out.appendSlice(allocator, "(return\n");
                try dumpNode(allocator, out, tree, val, depth + 1);
                try appendIndent(allocator, out, depth);
                try out.appendSlice(allocator, ")\n");
            }
        },
        .break_stmt => try out.appendSlice(allocator, "(break)\n"),
        .continue_stmt => try out.appendSlice(allocator, "(continue)\n"),
        .expr_stmt => {
            try out.appendSlice(allocator, "(expr-stmt\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .int_lit => {
            try out.appendSlice(allocator, "(int ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, ")\n");
        },
        .bool_lit => {
            try out.appendSlice(allocator, "(bool ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, ")\n");
        },
        .str_lit => {
            try out.appendSlice(allocator, "(str ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, ")\n");
        },
        .null_lit => try out.appendSlice(allocator, "(null)\n"),
        .ident => {
            try out.appendSlice(allocator, "(ident ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, ")\n");
        },
        .field_access => {
            try out.appendSlice(allocator, "(field .");
            try out.appendSlice(allocator, tree.tokenSlice(@enumFromInt(data.rhs)));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .index_access => {
            try out.appendSlice(allocator, "(index\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .call => {
            const range = tree.extraData(ExtraRange, data.rhs);
            try out.appendSlice(allocator, "(call\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            for (tree.extraNodeSlice(range.start, range.len)) |arg| {
                try dumpNode(allocator, out, tree, arg, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .unary => {
            try appendFmt(allocator, out, "(unary {s}\n", .{tree.tokenSlice(tok)});
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .binary => {
            try appendFmt(allocator, out, "(bin {s}\n", .{tree.tokenSlice(tok)});
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try dumpNode(allocator, out, tree, @enumFromInt(data.rhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .record_lit => {
            try out.appendSlice(allocator, "(record\n");
            for (tree.extraNodeSlice(data.lhs, data.rhs)) |field| {
                try dumpNode(allocator, out, tree, field, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .record_field_init => {
            try out.appendSlice(allocator, "(init ");
            try out.appendSlice(allocator, tree.tokenSlice(tok));
            try out.appendSlice(allocator, "\n");
            try dumpNode(allocator, out, tree, @enumFromInt(data.lhs), depth + 1);
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
        .array_lit => {
            try out.appendSlice(allocator, "(array\n");
            for (tree.extraNodeSlice(data.lhs, data.rhs)) |elem| {
                try dumpNode(allocator, out, tree, elem, depth + 1);
            }
            try appendIndent(allocator, out, depth);
            try out.appendSlice(allocator, ")\n");
        },
    }
}
