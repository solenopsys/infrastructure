const std = @import("std");
const lexer = @import("lexer.zig");
const ast_mod = @import("ast.zig");

pub const Token = lexer.Token;
pub const TokenIndex = lexer.TokenIndex;
pub const Ast = ast_mod.Ast;
pub const Node = ast_mod.Node;
pub const NodeIndex = ast_mod.NodeIndex;
pub const ExtraIndex = ast_mod.ExtraIndex;
pub const ExtraRange = ast_mod.ExtraRange;
pub const Diagnostic = ast_mod.Diagnostic;

pub const ParseOptions = struct {
    max_depth: u16 = 128,
};

pub fn parse(allocator: std.mem.Allocator, source: []const u8) std.mem.Allocator.Error!Ast {
    return parseWithOptions(allocator, source, .{});
}

pub fn parseWithOptions(
    allocator: std.mem.Allocator,
    source: []const u8,
    options: ParseOptions,
) std.mem.Allocator.Error!Ast {
    var tree = Ast{ .source = source };
    errdefer tree.deinit(allocator);

    // Tokenize upfront into flat MultiArrayList.
    var lex = lexer.Lexer.init(source);
    while (true) {
        const tok = lex.next();
        const tok_index: TokenIndex = @enumFromInt(tree.tokens.len);
        try tree.tokens.append(allocator, tok);
        if (tok.tag == .invalid) {
            try tree.diagnostics.append(allocator, .{
                .tag = .invalid_token,
                .token = tok_index,
            });
        }
        if (tok.tag == .eof) break;
    }

    // Reserve node 0 as `.root`.
    try tree.nodes.append(allocator, .{
        .tag = .root,
        .main_token = @enumFromInt(0),
        .data = .{},
    });

    var p = Parser{
        .allocator = allocator,
        .tree = &tree,
        .max_depth = options.max_depth,
    };
    try p.parseRoot();
    return tree;
}

const Parser = struct {
    allocator: std.mem.Allocator,
    tree: *Ast,
    pos: u32 = 0,
    depth: u16 = 0,
    max_depth: u16 = 128,

    const ParseError = error{ OutOfMemory, ParseFailed };

    fn parseRoot(self: *Parser) std.mem.Allocator.Error!void {
        var decls: std.ArrayList(u32) = .empty;
        defer decls.deinit(self.allocator);

        while (self.peekTag() != .eof) {
            const decl = self.parseTopLevelDecl() catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.ParseFailed => {
                    self.recoverTopLevel();
                    continue;
                },
            };
            try decls.append(self.allocator, @intFromEnum(decl));
        }

        const start = try self.appendExtraSlice(decls.items);
        self.tree.nodes.items(.data)[0] = .{
            .lhs = start,
            .rhs = @intCast(decls.items.len),
        };
    }

    fn recoverTopLevel(self: *Parser) void {
        if (self.peekTag() != .eof) self.pos += 1;
        while (self.peekTag() != .eof) {
            switch (self.peekTag()) {
                .kw_import, .kw_export, .kw_type, .kw_function => return,
                else => self.pos += 1,
            }
        }
    }

    fn parseTopLevelDecl(self: *Parser) ParseError!NodeIndex {
        return switch (self.peekTag()) {
            .kw_import => self.parseImportDecl(),
            .kw_type => self.parseTypeDecl(false),
            .kw_function => self.parseFnDecl(false),
            .kw_export => blk: {
                _ = self.advance();
                break :blk switch (self.peekTag()) {
                    .kw_type => self.parseTypeDecl(true),
                    .kw_function => self.parseFnDecl(true),
                    else => self.fail(.expected_top_level_decl),
                };
            },
            else => self.fail(.expected_top_level_decl),
        };
    }

    fn parseImportDecl(self: *Parser) ParseError!NodeIndex {
        const import_tok = self.advance();
        _ = try self.expect(.l_brace);

        var items: std.ArrayList(u32) = .empty;
        defer items.deinit(self.allocator);

        while (self.peekTag() != .r_brace and self.peekTag() != .eof) {
            const name_tok = try self.expectIdent();
            try items.append(self.allocator, @intFromEnum(name_tok));
            if (!self.eat(.comma)) break;
        }
        _ = try self.expect(.r_brace);
        _ = try self.expect(.kw_from);
        const path_tok = try self.expectString();

        const items_start = try self.appendExtraSlice(items.items);
        const extra = try self.appendExtraStruct(ast_mod.ImportDeclExtra{
            .items_start = items_start,
            .items_len = @intCast(items.items.len),
        });

        return self.addNode(.{
            .tag = .import_decl,
            .main_token = import_tok,
            .data = .{
                .lhs = extra,
                .rhs = @intFromEnum(path_tok),
            },
        });
    }

    fn parseTypeDecl(self: *Parser, is_export: bool) ParseError!NodeIndex {
        const type_tok = self.advance();
        const name_tok = try self.expectIdent();
        _ = try self.expect(.eq);
        const value_type = try self.parseType();

        const extra = try self.appendExtraStruct(ast_mod.TypeDeclExtra{
            .name_token = name_tok,
            .is_export = @intFromBool(is_export),
        });

        return self.addNode(.{
            .tag = .type_decl,
            .main_token = type_tok,
            .data = .{
                .lhs = extra,
                .rhs = @intFromEnum(value_type),
            },
        });
    }

    fn parseFnDecl(self: *Parser, is_export: bool) ParseError!NodeIndex {
        const fn_tok = self.advance();
        const name_tok = try self.expectIdent();
        _ = try self.expect(.l_paren);

        var params: std.ArrayList(u32) = .empty;
        defer params.deinit(self.allocator);

        while (self.peekTag() != .r_paren and self.peekTag() != .eof) {
            const param_name = try self.expectIdent();
            if (!self.eat(.colon)) {
                return self.fail(.expected_param_type);
            }
            const param_type = try self.parseType();
            const param_node = try self.addNode(.{
                .tag = .param,
                .main_token = param_name,
                .data = .{ .lhs = @intFromEnum(param_type) },
            });
            try params.append(self.allocator, @intFromEnum(param_node));
            if (!self.eat(.comma)) break;
        }
        _ = try self.expect(.r_paren);

        var ret_type: NodeIndex = .none;
        if (self.eat(.colon)) {
            ret_type = try self.parseType();
        }

        const body = try self.parseBlock();

        const params_start = try self.appendExtraSlice(params.items);
        const extra = try self.appendExtraStruct(ast_mod.FnDeclExtra{
            .name_token = name_tok,
            .is_export = @intFromBool(is_export),
            .params_start = params_start,
            .params_len = @intCast(params.items.len),
            .ret_type = ret_type,
        });

        return self.addNode(.{
            .tag = .fn_decl,
            .main_token = fn_tok,
            .data = .{
                .lhs = extra,
                .rhs = @intFromEnum(body),
            },
        });
    }

    // --- Type parsing ---

    fn parseType(self: *Parser) ParseError!NodeIndex {
        try self.enterDepth();
        defer self.exitDepth();

        const first = try self.parsePrimaryType();
        if (self.peekTag() != .pipe) return first;

        const first_pipe = self.peekToken();
        var variants: std.ArrayList(u32) = .empty;
        defer variants.deinit(self.allocator);
        try variants.append(self.allocator, @intFromEnum(first));

        while (self.eat(.pipe)) {
            const variant = try self.parsePrimaryType();
            try variants.append(self.allocator, @intFromEnum(variant));
        }

        const start = try self.appendExtraSlice(variants.items);
        return self.addNode(.{
            .tag = .type_union,
            .main_token = first_pipe,
            .data = .{
                .lhs = start,
                .rhs = @intCast(variants.items.len),
            },
        });
    }

    fn parsePrimaryType(self: *Parser) ParseError!NodeIndex {
        var base: NodeIndex = switch (self.peekTag()) {
            .ident => blk: {
                const tok = self.advance();
                if (std.mem.eql(u8, self.tree.tokenSlice(tok), "string") and
                    self.peekTag() == .l_bracket and !self.peekNewlineBefore())
                {
                    _ = self.advance(); // `[`
                    const len_expr = try self.parseExpr(0);
                    _ = try self.expect(.r_bracket);
                    break :blk try self.addNode(.{
                        .tag = .type_string,
                        .main_token = tok,
                        .data = .{ .lhs = @intFromEnum(len_expr) },
                    });
                }
                break :blk try self.addNode(.{
                    .tag = .type_ident,
                    .main_token = tok,
                });
            },
            .kw_null => try self.addNode(.{
                .tag = .type_null,
                .main_token = self.advance(),
            }),
            .str_lit => try self.addNode(.{
                .tag = .type_str_lit,
                .main_token = self.advance(),
            }),
            .l_brace => try self.parseRecordType(),
            else => return self.fail(.expected_type),
        };

        // Postfix array capacity `T[N]` (only on the same line).
        while (self.peekTag() == .l_bracket and !self.peekNewlineBefore()) {
            const l_bracket = self.advance();
            const len_expr = try self.parseExpr(0);
            _ = try self.expect(.r_bracket);
            base = try self.addNode(.{
                .tag = .type_array,
                .main_token = l_bracket,
                .data = .{
                    .lhs = @intFromEnum(base),
                    .rhs = @intFromEnum(len_expr),
                },
            });
        }

        return base;
    }

    fn parseRecordType(self: *Parser) ParseError!NodeIndex {
        const l_brace = self.advance();
        var fields: std.ArrayList(u32) = .empty;
        defer fields.deinit(self.allocator);

        while (self.peekTag() != .r_brace and self.peekTag() != .eof) {
            const field_name = try self.expectIdent();
            _ = try self.expect(.colon);
            const field_type = try self.parseType();
            const field_node = try self.addNode(.{
                .tag = .type_field,
                .main_token = field_name,
                .data = .{ .lhs = @intFromEnum(field_type) },
            });
            try fields.append(self.allocator, @intFromEnum(field_node));

            if (self.eat(.comma)) continue;
            if (self.peekTag() == .r_brace) break;
            if (!self.peekNewlineBefore()) {
                return self.fail(.expected_token);
            }
        }
        _ = try self.expect(.r_brace);

        const start = try self.appendExtraSlice(fields.items);
        return self.addNode(.{
            .tag = .type_record,
            .main_token = l_brace,
            .data = .{
                .lhs = start,
                .rhs = @intCast(fields.items.len),
            },
        });
    }

    // --- Statement parsing ---

    fn parseBlock(self: *Parser) ParseError!NodeIndex {
        try self.enterDepth();
        defer self.exitDepth();

        const l_brace = try self.expect(.l_brace);
        var stmts: std.ArrayList(u32) = .empty;
        defer stmts.deinit(self.allocator);

        while (self.peekTag() != .r_brace and self.peekTag() != .eof) {
            const stmt = try self.parseStmt();
            try stmts.append(self.allocator, @intFromEnum(stmt));

            if (self.peekTag() == .r_brace or self.peekTag() == .eof) break;
            if (!self.peekNewlineBefore()) {
                return self.fail(.expected_stmt_newline);
            }
        }
        _ = try self.expect(.r_brace);

        const start = try self.appendExtraSlice(stmts.items);
        return self.addNode(.{
            .tag = .block,
            .main_token = l_brace,
            .data = .{
                .lhs = start,
                .rhs = @intCast(stmts.items.len),
            },
        });
    }

    fn parseStmt(self: *Parser) ParseError!NodeIndex {
        return switch (self.peekTag()) {
            .kw_const, .kw_let => self.parseVarDecl(),
            .kw_if => self.parseIfStmt(),
            .kw_match => self.parseMatchStmt(),
            .kw_for => self.parseForRange(),
            .kw_return => self.parseReturnStmt(),
            .kw_break => self.addNode(.{
                .tag = .break_stmt,
                .main_token = self.advance(),
            }),
            .kw_continue => self.addNode(.{
                .tag = .continue_stmt,
                .main_token = self.advance(),
            }),
            else => self.parseAssignOrExprStmt(),
        };
    }

    fn parseVarDecl(self: *Parser) ParseError!NodeIndex {
        const kw_tok = self.advance();
        const name_tok = try self.expectIdent();

        var type_node: NodeIndex = .none;
        if (self.eat(.colon)) {
            type_node = try self.parseType();
        }

        if (!self.eat(.eq)) {
            return self.fail(.expected_initializer);
        }
        const init_expr = try self.parseExpr(0);

        const extra = try self.appendExtraStruct(ast_mod.VarDeclExtra{
            .name_token = name_tok,
            .type_node = type_node,
        });

        return self.addNode(.{
            .tag = .var_decl,
            .main_token = kw_tok,
            .data = .{
                .lhs = extra,
                .rhs = @intFromEnum(init_expr),
            },
        });
    }

    fn parseIfStmt(self: *Parser) ParseError!NodeIndex {
        try self.enterDepth();
        defer self.exitDepth();

        const if_tok = self.advance();
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr(0);
        _ = try self.expect(.r_paren);
        const then_block = try self.parseBlock();

        var else_node: NodeIndex = .none;
        if (self.eat(.kw_else)) {
            if (self.peekTag() == .kw_if) {
                else_node = try self.parseIfStmt();
            } else {
                else_node = try self.parseBlock();
            }
        }

        const extra = try self.appendExtraStruct(ast_mod.IfStmtExtra{
            .then_block = then_block,
            .else_node = else_node,
        });

        return self.addNode(.{
            .tag = .if_stmt,
            .main_token = if_tok,
            .data = .{
                .lhs = @intFromEnum(cond),
                .rhs = extra,
            },
        });
    }

    fn parseMatchStmt(self: *Parser) ParseError!NodeIndex {
        try self.enterDepth();
        defer self.exitDepth();

        const match_tok = self.advance();
        _ = try self.expect(.l_paren);
        const subject = try self.parseExpr(0);
        _ = try self.expect(.r_paren);
        _ = try self.expect(.l_brace);

        var arms: std.ArrayList(u32) = .empty;
        defer arms.deinit(self.allocator);

        while (self.peekTag() != .r_brace and self.peekTag() != .eof) {
            const tag_tok = try self.expectString();
            _ = try self.expect(.fat_arrow);
            const arm_body = try self.parseBlock();
            const arm_node = try self.addNode(.{
                .tag = .match_arm,
                .main_token = tag_tok,
                .data = .{ .lhs = @intFromEnum(arm_body) },
            });
            try arms.append(self.allocator, @intFromEnum(arm_node));

            if (self.eat(.comma)) continue;
            if (self.peekTag() == .r_brace) break;
            if (!self.peekNewlineBefore()) {
                return self.fail(.expected_stmt_newline);
            }
        }
        _ = try self.expect(.r_brace);

        const arms_start = try self.appendExtraSlice(arms.items);
        const range_extra = try self.appendExtraStruct(ExtraRange{
            .start = arms_start,
            .len = @intCast(arms.items.len),
        });

        return self.addNode(.{
            .tag = .match_stmt,
            .main_token = match_tok,
            .data = .{
                .lhs = @intFromEnum(subject),
                .rhs = range_extra,
            },
        });
    }

    fn parseForRange(self: *Parser) ParseError!NodeIndex {
        const for_tok = self.advance();
        _ = try self.expect(.l_paren);
        const iter_tok = try self.expectIdent();
        _ = try self.expect(.kw_in);
        const lo_expr = try self.parseExpr(0);
        _ = try self.expect(.dot_dot);
        const hi_expr = try self.parseExpr(0);
        _ = try self.expect(.r_paren);
        const body = try self.parseBlock();

        const extra = try self.appendExtraStruct(ast_mod.ForRangeExtra{
            .iter_token = iter_tok,
            .lo_expr = lo_expr,
            .hi_expr = hi_expr,
        });

        return self.addNode(.{
            .tag = .for_range,
            .main_token = for_tok,
            .data = .{
                .lhs = extra,
                .rhs = @intFromEnum(body),
            },
        });
    }

    fn parseReturnStmt(self: *Parser) ParseError!NodeIndex {
        const ret_tok = self.advance();
        var value: NodeIndex = .none;
        if (self.peekTag() != .r_brace and self.peekTag() != .eof and !self.peekNewlineBefore()) {
            value = try self.parseExpr(0);
        }
        return self.addNode(.{
            .tag = .return_stmt,
            .main_token = ret_tok,
            .data = .{ .lhs = @intFromEnum(value) },
        });
    }

    fn parseAssignOrExprStmt(self: *Parser) ParseError!NodeIndex {
        const first_tok = self.peekToken();
        const lhs = try self.parseExpr(0);

        if (!self.peekNewlineBefore()) {
            switch (self.peekTag()) {
                .eq, .plus_eq, .minus_eq => {
                    const op_tok = self.advance();
                    const rhs = self.parseExpr(0) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        error.ParseFailed => return error.ParseFailed,
                    };
                    return self.addNode(.{
                        .tag = .assign,
                        .main_token = op_tok,
                        .data = .{
                            .lhs = @intFromEnum(lhs),
                            .rhs = @intFromEnum(rhs),
                        },
                    });
                },
                else => {},
            }
        }

        return self.addNode(.{
            .tag = .expr_stmt,
            .main_token = first_tok,
            .data = .{ .lhs = @intFromEnum(lhs) },
        });
    }

    // --- Expression parsing (Pratt) ---

    fn infixPrec(tag: Token.Tag) u8 {
        return switch (tag) {
            .pipe_pipe => 1,
            .amp_amp => 2,
            .eq_eq, .bang_eq => 3,
            .lt, .le, .gt, .ge => 4,
            .pipe => 5,
            .caret => 6,
            .amp => 7,
            .shl, .shr => 8,
            .plus, .minus => 9,
            .star, .slash, .percent => 10,
            else => 0,
        };
    }

    fn isComparisonOp(tag: Token.Tag) bool {
        return switch (tag) {
            .lt, .le, .gt, .ge, .eq_eq, .bang_eq => true,
            else => false,
        };
    }

    fn parseExpr(self: *Parser, min_prec: u8) ParseError!NodeIndex {
        try self.enterDepth();
        defer self.exitDepth();

        var lhs = try self.parsePrefixExpr();

        while (true) {
            const op_tag = self.peekTag();
            const prec = infixPrec(op_tag);
            if (prec == 0 or prec < min_prec) break;
            if (self.peekNewlineBefore()) break;

            const op_tok = self.advance();
            const rhs = try self.parseExpr(prec + 1);

            // Chained comparisons (e.g. `a < b < c` or `a == b == c`) are forbidden.
            if (isComparisonOp(op_tag) and !self.peekNewlineBefore() and isComparisonOp(self.peekTag())) {
                return self.fail(.chained_comparison_forbidden);
            }

            lhs = try self.addNode(.{
                .tag = .binary,
                .main_token = op_tok,
                .data = .{
                    .lhs = @intFromEnum(lhs),
                    .rhs = @intFromEnum(rhs),
                },
            });
        }

        return lhs;
    }

    fn parsePrefixExpr(self: *Parser) ParseError!NodeIndex {
        switch (self.peekTag()) {
            .bang, .tilde, .minus => {
                const op_tok = self.advance();
                const operand = try self.parsePrefixExpr();
                return self.addNode(.{
                    .tag = .unary,
                    .main_token = op_tok,
                    .data = .{ .lhs = @intFromEnum(operand) },
                });
            },
            else => return self.parsePostfixExpr(),
        }
    }

    fn parsePostfixExpr(self: *Parser) ParseError!NodeIndex {
        var expr = try self.parsePrimaryExpr();

        while (true) {
            if (self.peekNewlineBefore()) break;
            switch (self.peekTag()) {
                .dot => {
                    const dot_tok = self.advance();
                    const field_tok = try self.expectIdent();
                    expr = try self.addNode(.{
                        .tag = .field_access,
                        .main_token = dot_tok,
                        .data = .{
                            .lhs = @intFromEnum(expr),
                            .rhs = @intFromEnum(field_tok),
                        },
                    });
                },
                .l_bracket => {
                    const l_bracket = self.advance();
                    const index_expr = try self.parseExpr(0);
                    _ = try self.expect(.r_bracket);
                    expr = try self.addNode(.{
                        .tag = .index_access,
                        .main_token = l_bracket,
                        .data = .{
                            .lhs = @intFromEnum(expr),
                            .rhs = @intFromEnum(index_expr),
                        },
                    });
                },
                .l_paren => {
                    const l_paren = self.advance();
                    var args: std.ArrayList(u32) = .empty;
                    defer args.deinit(self.allocator);

                    while (self.peekTag() != .r_paren and self.peekTag() != .eof) {
                        const arg = try self.parseExpr(0);
                        try args.append(self.allocator, @intFromEnum(arg));
                        if (!self.eat(.comma)) break;
                    }
                    _ = try self.expect(.r_paren);

                    const args_start = try self.appendExtraSlice(args.items);
                    const range_extra = try self.appendExtraStruct(ExtraRange{
                        .start = args_start,
                        .len = @intCast(args.items.len),
                    });

                    expr = try self.addNode(.{
                        .tag = .call,
                        .main_token = l_paren,
                        .data = .{
                            .lhs = @intFromEnum(expr),
                            .rhs = range_extra,
                        },
                    });
                },
                else => break,
            }
        }

        return expr;
    }

    fn parsePrimaryExpr(self: *Parser) ParseError!NodeIndex {
        return switch (self.peekTag()) {
            .int_lit => self.addNode(.{ .tag = .int_lit, .main_token = self.advance() }),
            .kw_true, .kw_false => self.addNode(.{ .tag = .bool_lit, .main_token = self.advance() }),
            .str_lit => self.addNode(.{ .tag = .str_lit, .main_token = self.advance() }),
            .kw_null => self.addNode(.{ .tag = .null_lit, .main_token = self.advance() }),
            .ident => self.addNode(.{ .tag = .ident, .main_token = self.advance() }),
            .l_paren => blk: {
                _ = self.advance();
                const inner = try self.parseExpr(0);
                _ = try self.expect(.r_paren);
                break :blk inner;
            },
            .l_bracket => self.parseArrayLit(),
            .l_brace => self.parseRecordLit(),
            else => self.fail(.expected_expr),
        };
    }

    fn parseArrayLit(self: *Parser) ParseError!NodeIndex {
        const l_bracket = self.advance();
        var elems: std.ArrayList(u32) = .empty;
        defer elems.deinit(self.allocator);

        while (self.peekTag() != .r_bracket and self.peekTag() != .eof) {
            const elem = try self.parseExpr(0);
            try elems.append(self.allocator, @intFromEnum(elem));
            if (!self.eat(.comma)) break;
        }
        _ = try self.expect(.r_bracket);

        const start = try self.appendExtraSlice(elems.items);
        return self.addNode(.{
            .tag = .array_lit,
            .main_token = l_bracket,
            .data = .{
                .lhs = start,
                .rhs = @intCast(elems.items.len),
            },
        });
    }

    fn parseRecordLit(self: *Parser) ParseError!NodeIndex {
        const l_brace = self.advance();
        var fields: std.ArrayList(u32) = .empty;
        defer fields.deinit(self.allocator);

        while (self.peekTag() != .r_brace and self.peekTag() != .eof) {
            const name_tok = try self.expectIdent();
            _ = try self.expect(.colon);
            const value = try self.parseExpr(0);
            const field_node = try self.addNode(.{
                .tag = .record_field_init,
                .main_token = name_tok,
                .data = .{ .lhs = @intFromEnum(value) },
            });
            try fields.append(self.allocator, @intFromEnum(field_node));
            if (!self.eat(.comma)) break;
        }
        _ = try self.expect(.r_brace);

        const start = try self.appendExtraSlice(fields.items);
        return self.addNode(.{
            .tag = .record_lit,
            .main_token = l_brace,
            .data = .{
                .lhs = start,
                .rhs = @intCast(fields.items.len),
            },
        });
    }

    // --- Low-level helpers ---

    fn enterDepth(self: *Parser) ParseError!void {
        if (self.depth >= self.max_depth) {
            return self.fail(.max_nesting_depth_exceeded);
        }
        self.depth += 1;
    }

    fn exitDepth(self: *Parser) void {
        self.depth -= 1;
    }

    fn peekToken(self: *const Parser) TokenIndex {
        return @enumFromInt(self.pos);
    }

    fn peekTag(self: *const Parser) Token.Tag {
        return self.tree.tokens.items(.tag)[self.pos];
    }

    fn peekNewlineBefore(self: *const Parser) bool {
        return self.tree.tokens.items(.newline_before)[self.pos];
    }

    fn advance(self: *Parser) TokenIndex {
        const tok: TokenIndex = @enumFromInt(self.pos);
        if (self.peekTag() != .eof) {
            self.pos += 1;
        }
        return tok;
    }

    fn eat(self: *Parser, tag: Token.Tag) bool {
        if (self.peekTag() == tag) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    fn expect(self: *Parser, tag: Token.Tag) ParseError!TokenIndex {
        if (self.peekTag() == tag) {
            return self.advance();
        }
        return self.fail(.expected_token);
    }

    fn expectIdent(self: *Parser) ParseError!TokenIndex {
        if (self.peekTag() == .ident) {
            return self.advance();
        }
        return self.fail(.expected_ident);
    }

    fn expectString(self: *Parser) ParseError!TokenIndex {
        if (self.peekTag() == .str_lit) {
            return self.advance();
        }
        return self.fail(.expected_string);
    }

    fn fail(self: *Parser, tag: Diagnostic.Tag) ParseError {
        try self.tree.diagnostics.append(self.allocator, .{
            .tag = tag,
            .token = self.peekToken(),
        });
        return error.ParseFailed;
    }

    fn addNode(self: *Parser, node: Node) std.mem.Allocator.Error!NodeIndex {
        const idx: NodeIndex = @enumFromInt(self.tree.nodes.len);
        try self.tree.nodes.append(self.allocator, node);
        return idx;
    }

    fn appendExtraSlice(self: *Parser, items: []const u32) std.mem.Allocator.Error!ExtraIndex {
        const start: ExtraIndex = @intCast(self.tree.extra_data.items.len);
        try self.tree.extra_data.appendSlice(self.allocator, items);
        return start;
    }

    fn appendExtraStruct(self: *Parser, value: anytype) std.mem.Allocator.Error!ExtraIndex {
        const start: ExtraIndex = @intCast(self.tree.extra_data.items.len);
        const info = @typeInfo(@TypeOf(value)).@"struct";
        try self.tree.extra_data.ensureUnusedCapacity(self.allocator, info.field_names.len);
        inline for (info.field_names, info.field_types) |field_name, FieldType| {
            const v = @field(value, field_name);
            const raw: u32 = switch (@typeInfo(FieldType)) {
                .@"enum" => @intFromEnum(v),
                else => v,
            };
            self.tree.extra_data.appendAssumeCapacity(raw);
        }
        return start;
    }
};
