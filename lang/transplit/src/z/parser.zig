const std = @import("std");
const lexer_mod = @import("lexer.zig");
const ast = @import("ast.zig");

const Lexer = lexer_mod.Lexer;
const Token = lexer_mod.Token;
const Tag = lexer_mod.Tag;

pub const ParseError = error{
    UnexpectedToken,
    DisallowedInProfile,
    UnterminatedTemplate,
    MismatchedJsxTag,
    OutOfMemory,
};

pub const Diagnostic = struct {
    line: u32 = 1,
    col: u32 = 1,
    message: []const u8 = "",
};

pub const Parser = struct {
    allocator: std.mem.Allocator,
    src: []const u8,
    profile: ast.Profile,
    lex: Lexer,
    cur: Token,
    prev: Token,
    diag: Diagnostic = .{},

    pub fn init(allocator: std.mem.Allocator, src: []const u8, profile: ast.Profile) Parser {
        var lex = Lexer.init(src);
        const first = lex.next();
        return .{
            .allocator = allocator,
            .src = src,
            .profile = profile,
            .lex = lex,
            .cur = first,
            .prev = first,
        };
    }

    fn fail(self: *Parser, err: ParseError, msg: []const u8) ParseError {
        if (self.diag.message.len == 0) {
            self.diag = .{ .line = self.cur.line, .col = self.cur.col, .message = msg };
        }
        return err;
    }

    fn advance(self: *Parser) Token {
        self.prev = self.cur;
        self.cur = self.lex.next();
        return self.prev;
    }

    fn expect(self: *Parser, tag: Tag, msg: []const u8) ParseError!Token {
        if (self.cur.tag != tag) return self.fail(error.UnexpectedToken, msg);
        return self.advance();
    }

    fn match(self: *Parser, tag: Tag) bool {
        if (self.cur.tag == tag) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    fn skipSemi(self: *Parser) void {
        while (self.cur.tag == .semicolon) _ = self.advance();
    }

    fn spanOf(tok: Token) ast.Span {
        return .{ .start = tok.start, .end = tok.end, .line = tok.line, .col = tok.col };
    }

    fn allocExpr(self: *Parser, span: ast.Span, kind: ast.Expr.Kind) ParseError!*ast.Expr {
        const node = try self.allocator.create(ast.Expr);
        node.* = .{ .span = span, .kind = kind };
        return node;
    }

    fn allocType(self: *Parser, ty: ast.TypeExpr) ParseError!*ast.TypeExpr {
        const node = try self.allocator.create(ast.TypeExpr);
        node.* = ty;
        return node;
    }

    pub fn parseProgram(self: *Parser) ParseError!ast.Program {
        var items: std.ArrayList(ast.Stmt) = .empty;
        while (self.cur.tag != .eof) {
            self.skipSemi();
            if (self.cur.tag == .eof) break;
            try items.append(self.allocator, try self.parseTopLevel());
            self.skipSemi();
        }
        return .{ .items = items.items };
    }

    fn parseTopLevel(self: *Parser) ParseError!ast.Stmt {
        const start_tok = self.cur;
        const is_pub = self.match(.kw_pub);

        if (self.cur.tag == .kw_import) {
            if (is_pub) return self.fail(error.UnexpectedToken, "'pub' cannot precede 'import'");
            return self.parseImport();
        }
        if (self.cur.tag == .kw_type) return self.parseTypeDecl(is_pub, start_tok);
        if (self.cur.tag == .kw_enum) return self.parseEnumDecl(is_pub, start_tok);
        if (self.cur.tag == .kw_union) return self.parseUnionDecl(is_pub, start_tok);
        if (self.cur.tag == .kw_error and self.peekNextTag() == .ident) {
            return self.parseErrorDecl(is_pub, start_tok);
        }
        if (self.cur.tag == .kw_async or self.cur.tag == .kw_fn) {
            return self.parseFnDecl(is_pub, start_tok);
        }
        if (self.cur.tag == .kw_const or self.cur.tag == .kw_var) {
            if (self.profile == .cz and self.cur.tag == .kw_var) {
                return self.fail(error.DisallowedInProfile, "top-level 'var' is disallowed in Contract Z (.cz)");
            }
            return self.parseVarDecl(is_pub, start_tok);
        }

        if (is_pub) return self.fail(error.UnexpectedToken, "expected declaration after 'pub'");
        if (!self.profile.isScript()) {
            return self.fail(error.DisallowedInProfile, "top-level statements are disallowed in Contract Z (.cz)");
        }
        return self.parseStmt();
    }

    fn peekNextTag(self: *Parser) Tag {
        const saved_lex = self.lex.save();
        const next_tok = self.lex.next();
        self.lex.restore(saved_lex);
        return next_tok.tag;
    }

    fn parseImport(self: *Parser) ParseError!ast.Stmt {
        const start = self.advance(); // import
        var kind: ast.ImportKind = .side_effect;
        var source: []const u8 = "";

        if (self.match(.l_brace)) {
            var specs: std.ArrayList(ast.ImportSpecifier) = .empty;
            while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
                const name = try self.expect(.ident, "expected import identifier");
                var alias_name: ?[]const u8 = null;
                if (self.match(.kw_as)) {
                    alias_name = (try self.expect(.ident, "expected alias identifier")).slice(self.src);
                }
                try specs.append(self.allocator, .{ .name = name.slice(self.src), .alias = alias_name });
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.r_brace, "expected '}'");
            _ = try self.expect(.kw_from, "expected 'from'");
            source = (try self.expect(.string_lit, "expected module path string")).slice(self.src);
            kind = .{ .named = specs.items };
        } else if (self.cur.tag == .ident) {
            const name = self.advance();
            _ = try self.expect(.kw_from, "expected 'from'");
            source = (try self.expect(.string_lit, "expected module path string")).slice(self.src);
            kind = .{ .default = name.slice(self.src) };
        } else if (self.cur.tag == .string_lit) {
            if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "side-effect import is disallowed in .cz");
            }
            source = self.advance().slice(self.src);
            kind = .side_effect;
        } else {
            return self.fail(error.UnexpectedToken, "invalid import declaration");
        }

        return .{
            .span = spanOf(start),
            .kind = .{ .import_decl = .{ .kind = kind, .source = source } },
        };
    }

    fn parseTypeDecl(self: *Parser, is_pub: bool, start: Token) ParseError!ast.Stmt {
        _ = self.advance(); // type
        const name = (try self.expect(.ident, "expected type name")).slice(self.src);

        var type_params: std.ArrayList([]const u8) = .empty;
        if (self.match(.lt)) {
            if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "generic type parameters are disallowed in .cz");
            }
            while (self.cur.tag != .gt and self.cur.tag != .eof) {
                try type_params.append(self.allocator, (try self.expect(.ident, "expected type parameter")).slice(self.src));
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.gt, "expected '>'");
        }

        if (self.match(.assign)) {
            const alias_ty = try self.parseType();
            return .{
                .span = spanOf(start),
                .kind = .{ .type_decl = .{
                    .is_pub = is_pub,
                    .name = name,
                    .type_params = type_params.items,
                    .body = .{ .alias = alias_ty },
                } },
            };
        }

        const fields = try self.parseTypeFieldBlock();
        return .{
            .span = spanOf(start),
            .kind = .{ .type_decl = .{
                .is_pub = is_pub,
                .name = name,
                .type_params = type_params.items,
                .body = .{ .record = fields },
            } },
        };
    }

    fn parseTypeFieldBlock(self: *Parser) ParseError![]const ast.TypeField {
        _ = try self.expect(.l_brace, "expected '{'");
        var fields: std.ArrayList(ast.TypeField) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            const fname_tok = self.cur;
            const fname = try self.expectIdentOrKeyword();
            _ = try self.expect(.colon, "expected ':'");
            const fty = try self.parseType();
            try fields.append(self.allocator, .{
                .name = fname,
                .ty = fty,
                .span = spanOf(fname_tok),
            });
            _ = self.match(.comma) or self.match(.semicolon);
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return fields.items;
    }

    fn parseEnumDecl(self: *Parser, is_pub: bool, start: Token) ParseError!ast.Stmt {
        _ = self.advance(); // enum
        const name = (try self.expect(.ident, "expected enum name")).slice(self.src);
        _ = try self.expect(.l_brace, "expected '{'");
        var variants: std.ArrayList(ast.EnumVariant) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            const vname = (try self.expect(.ident, "expected enum variant name")).slice(self.src);
            var val: ?[]const u8 = null;
            if (self.match(.assign)) {
                val = (try self.expect(.int_lit, "expected integer discriminant")).slice(self.src);
            }
            try variants.append(self.allocator, .{ .name = vname, .value = val });
            _ = self.match(.comma) or self.match(.semicolon);
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return .{
            .span = spanOf(start),
            .kind = .{ .enum_decl = .{ .is_pub = is_pub, .name = name, .variants = variants.items } },
        };
    }

    fn parseUnionDecl(self: *Parser, is_pub: bool, start: Token) ParseError!ast.Stmt {
        _ = self.advance(); // union
        const name = (try self.expect(.ident, "expected union name")).slice(self.src);
        _ = try self.expect(.l_brace, "expected '{'");
        var variants: std.ArrayList(ast.UnionVariant) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            const vname = (try self.expect(.ident, "expected union variant name")).slice(self.src);
            var payload: ast.UnionVariantPayload = .none;
            if (self.match(.colon)) {
                payload = .{ .single_type = try self.parseType() };
            } else if (self.cur.tag == .l_brace) {
                payload = .{ .record = try self.parseTypeFieldBlock() };
            }
            try variants.append(self.allocator, .{ .name = vname, .payload = payload });
            _ = self.match(.comma) or self.match(.semicolon);
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return .{
            .span = spanOf(start),
            .kind = .{ .union_decl = .{ .is_pub = is_pub, .name = name, .variants = variants.items } },
        };
    }

    fn parseErrorDecl(self: *Parser, is_pub: bool, start: Token) ParseError!ast.Stmt {
        _ = self.advance(); // error
        const name = (try self.expect(.ident, "expected error set name")).slice(self.src);
        _ = try self.expect(.l_brace, "expected '{'");
        var variants: std.ArrayList([]const u8) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            try variants.append(self.allocator, (try self.expect(.ident, "expected error variant")).slice(self.src));
            _ = self.match(.comma) or self.match(.semicolon);
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return .{
            .span = spanOf(start),
            .kind = .{ .error_decl = .{ .is_pub = is_pub, .name = name, .variants = variants.items } },
        };
    }

    fn parseFnDecl(self: *Parser, is_pub: bool, start: Token) ParseError!ast.Stmt {
        const is_async = self.match(.kw_async);
        if (is_async and !self.profile.isScript()) {
            return self.fail(error.DisallowedInProfile, "'async' is disallowed in Contract Z (.cz)");
        }
        _ = try self.expect(.kw_fn, "expected 'fn'");
        const name = (try self.expect(.ident, "expected function name")).slice(self.src);
        const params = try self.parseParamList();
        var ret_ty: ?*const ast.TypeExpr = null;
        if (self.cur.tag != .l_brace) {
            ret_ty = try self.parseType();
        }
        const body = try self.parseBlock();
        return .{
            .span = spanOf(start),
            .kind = .{ .fn_decl = .{
                .is_pub = is_pub,
                .is_async = is_async,
                .name = name,
                .params = params,
                .ret_ty = ret_ty,
                .body = body,
            } },
        };
    }

    fn parseParamList(self: *Parser) ParseError![]const ast.Param {
        _ = try self.expect(.l_paren, "expected '('");
        var params: std.ArrayList(ast.Param) = .empty;
        while (self.cur.tag != .r_paren and self.cur.tag != .eof) {
            const pname = (try self.expect(.ident, "expected parameter name")).slice(self.src);
            var pty: ?*const ast.TypeExpr = null;
            var pdef: ?*const ast.Expr = null;
            if (self.match(.colon)) {
                pty = try self.parseType();
            } else if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "parameter type annotation is required in .cz");
            }
            if (self.match(.assign)) {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "default parameters are disallowed in .cz");
                }
                pdef = try self.parseExpr(0);
            }
            try params.append(self.allocator, .{ .name = pname, .ty = pty, .default = pdef });
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_paren, "expected ')'");
        return params.items;
    }

    fn parseType(self: *Parser) ParseError!*const ast.TypeExpr {
        if (self.match(.bang)) {
            const ok = try self.parseType();
            return self.allocType(.{ .error_union = .{ .err = null, .ok = ok } });
        }
        var ty = try self.parsePrimaryType();
        while (true) {
            if (self.match(.question)) {
                ty = try self.allocType(.{ .optional = ty });
            } else if (self.match(.l_bracket)) {
                if (self.match(.r_bracket)) {
                    if (!self.profile.isScript()) {
                        return self.fail(error.DisallowedInProfile, "dynamic slice T[] is disallowed in .cz");
                    }
                    ty = try self.allocType(.{ .slice = ty });
                } else {
                    const len_tok = try self.expect(.int_lit, "expected fixed array length");
                    _ = try self.expect(.r_bracket, "expected ']'");
                    ty = try self.allocType(.{ .array = .{ .elem = ty, .len = len_tok.slice(self.src) } });
                }
            } else if (self.match(.bang)) {
                const ok = try self.parseType();
                return self.allocType(.{ .error_union = .{ .err = ty, .ok = ok } });
            } else {
                break;
            }
        }
        return ty;
    }

    fn parsePrimaryType(self: *Parser) ParseError!*const ast.TypeExpr {
        if (self.match(.kw_fn)) {
            if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "function types are disallowed in .cz");
            }
            _ = try self.expect(.l_paren, "expected '('");
            var params: std.ArrayList(*const ast.TypeExpr) = .empty;
            while (self.cur.tag != .r_paren and self.cur.tag != .eof) {
                try params.append(self.allocator, try self.parseType());
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.r_paren, "expected ')'");
            var ret: ?*const ast.TypeExpr = null;
            if (self.cur.tag == .ident or self.cur.tag == .kw_fn or self.cur.tag == .bang) {
                ret = try self.parseType();
            }
            return self.allocType(.{ .fn_type = .{ .params = params.items, .ret = ret } });
        }

        const name_tok = try self.expect(.ident, "expected type name");
        const name = name_tok.slice(self.src);

        if (std.mem.eql(u8, name, "string") and self.cur.tag == .l_bracket) {
            const saved_lex = self.lex.save();
            const saved_cur = self.cur;
            const saved_prev = self.prev;
            _ = self.advance(); // [
            if (self.cur.tag == .int_lit) {
                const cap = self.advance().slice(self.src);
                _ = try self.expect(.r_bracket, "expected ']'");
                return self.allocType(.{ .bounded_string = cap });
            }
            self.lex.restore(saved_lex);
            self.cur = saved_cur;
            self.prev = saved_prev;
        }

        if (self.cur.tag == .lt) {
            if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "generic types are disallowed in .cz");
            }
            _ = self.advance();
            var args: std.ArrayList(*const ast.TypeExpr) = .empty;
            while (self.cur.tag != .gt and self.cur.tag != .eof) {
                try args.append(self.allocator, try self.parseType());
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.gt, "expected '>'");
            return self.allocType(.{ .generic = .{ .name = name, .args = args.items } });
        }

        return self.allocType(.{ .named = name });
    }

    fn parseBlock(self: *Parser) ParseError![]const ast.Stmt {
        _ = try self.expect(.l_brace, "expected '{'");
        var stmts: std.ArrayList(ast.Stmt) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            self.skipSemi();
            if (self.cur.tag == .r_brace or self.cur.tag == .eof) break;
            try stmts.append(self.allocator, try self.parseStmt());
            self.skipSemi();
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return stmts.items;
    }

    fn parseStmt(self: *Parser) ParseError!ast.Stmt {
        const start = self.cur;
        switch (self.cur.tag) {
            .kw_const, .kw_var => return self.parseVarDecl(false, start),
            .kw_if => return self.parseIfStmt(),
            .kw_for => return self.parseForStmt(),
            .kw_while => return self.parseWhileStmt(),
            .kw_throw => {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "'throw' is disallowed in .cz");
                }
                _ = self.advance();
                const val = try self.parseExpr(0);
                return .{ .span = spanOf(start), .kind = .{ .throw_stmt = val } };
            },
            .kw_try => {
                if (self.peekNextTag() == .l_brace) {
                    if (!self.profile.isScript()) {
                        return self.fail(error.DisallowedInProfile, "try/catch block is disallowed in .cz");
                    }
                    _ = self.advance(); // try
                    const body = try self.parseBlock();
                    var err_b: ?[]const u8 = null;
                    var handler: ?[]const ast.Stmt = null;
                    var fin: ?[]const ast.Stmt = null;
                    if (self.match(.kw_catch)) {
                        if (self.match(.pipe)) {
                            err_b = (try self.expect(.ident, "expected catch error name")).slice(self.src);
                            _ = try self.expect(.pipe, "expected '|'");
                        }
                        handler = try self.parseBlock();
                    }
                    if (self.match(.kw_finally)) {
                        fin = try self.parseBlock();
                    }
                    if (handler == null and fin == null) {
                        return self.fail(error.UnexpectedToken, "expected 'catch' or 'finally' after try block");
                    }
                    return .{ .span = spanOf(start), .kind = .{ .try_catch_stmt = .{
                        .body = body,
                        .err_binding = err_b,
                        .handler = handler,
                        .finalizer = fin,
                    } } };
                }
            },
            .kw_return => {
                _ = self.advance();
                var val: ?*const ast.Expr = null;
                if (self.cur.tag != .semicolon and self.cur.tag != .r_brace and self.cur.tag != .eof and self.cur.line == start.line) {
                    val = try self.parseExpr(0);
                }
                return .{ .span = spanOf(start), .kind = .{ .return_stmt = val } };
            },
            .kw_break => {
                _ = self.advance();
                return .{ .span = spanOf(start), .kind = .break_stmt };
            },
            .kw_continue => {
                _ = self.advance();
                return .{ .span = spanOf(start), .kind = .continue_stmt };
            },
            .kw_fn, .kw_async => {
                if (self.cur.tag == .kw_fn and self.peekNextTag() == .ident) {
                    return self.parseFnDecl(false, start);
                }
                if (self.cur.tag == .kw_async and self.peekNextTag() == .kw_fn) {
                    const saved_lex = self.lex.save();
                    const saved_cur = self.cur;
                    const saved_prev = self.prev;
                    _ = self.advance();
                    _ = self.advance();
                    const is_decl = self.cur.tag == .ident;
                    self.lex.restore(saved_lex);
                    self.cur = saved_cur;
                    self.prev = saved_prev;
                    if (is_decl) return self.parseFnDecl(false, start);
                }
            },
            else => {},
        }

        const expr = try self.parseExpr(0);
        if (assignOpFromTag(self.cur.tag)) |op| {
            _ = self.advance();
            const rhs = try self.parseExpr(0);
            return .{ .span = spanOf(start), .kind = .{ .assign_stmt = .{ .lhs = expr, .op = op, .rhs = rhs } } };
        }
        return .{ .span = spanOf(start), .kind = .{ .expr_stmt = expr } };
    }

    fn parseVarDecl(self: *Parser, is_pub: bool, start: Token) ParseError!ast.Stmt {
        const is_const = self.advance().tag == .kw_const;
        const pattern = try self.parseBindingPattern();
        var ty: ?*const ast.TypeExpr = null;
        if (self.match(.colon)) {
            ty = try self.parseType();
        }
        _ = try self.expect(.assign, "expected '=' in variable declaration");
        const init_expr = try self.parseExpr(0);
        return .{
            .span = spanOf(start),
            .kind = .{ .var_decl = .{
                .is_pub = is_pub,
                .is_const = is_const,
                .pattern = pattern,
                .ty = ty,
                .init = init_expr,
            } },
        };
    }

    fn parseBindingPattern(self: *Parser) ParseError!ast.BindingPattern {
        if (self.match(.l_brace)) {
            if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "destructuring is disallowed in .cz");
            }
            var fields: std.ArrayList(ast.ObjectPatternField) = .empty;
            while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
                const key = try self.expectIdentOrKeyword();
                var alias: ?[]const u8 = null;
                if (self.match(.colon)) {
                    alias = (try self.expect(.ident, "expected alias name")).slice(self.src);
                }
                try fields.append(self.allocator, .{ .key = key, .alias = alias });
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.r_brace, "expected '}'");
            return .{ .object = fields.items };
        }
        if (self.match(.l_bracket)) {
            if (!self.profile.isScript()) {
                return self.fail(error.DisallowedInProfile, "destructuring is disallowed in .cz");
            }
            var names: std.ArrayList([]const u8) = .empty;
            while (self.cur.tag != .r_bracket and self.cur.tag != .eof) {
                try names.append(self.allocator, (try self.expect(.ident, "expected binding name")).slice(self.src));
                if (!self.match(.comma)) break;
            }
            _ = try self.expect(.r_bracket, "expected ']'");
            return .{ .array = names.items };
        }
        const name = (try self.expect(.ident, "expected identifier")).slice(self.src);
        return .{ .ident = name };
    }

    fn parseIfStmt(self: *Parser) ParseError!ast.Stmt {
        const start = self.advance(); // if
        _ = try self.expect(.l_paren, "expected '(' after 'if'");
        const cond = try self.parseExpr(0);
        _ = try self.expect(.r_paren, "expected ')'");
        const then_body = try self.parseBlock();
        var else_body: ?[]const Stmt = null;
        if (self.match(.kw_else)) {
            if (self.cur.tag == .kw_if) {
                const nested = try self.allocator.alloc(ast.Stmt, 1);
                nested[0] = try self.parseIfStmt();
                else_body = nested;
            } else {
                else_body = try self.parseBlock();
            }
        }
        return .{
            .span = spanOf(start),
            .kind = .{ .if_stmt = .{ .cond = cond, .then_body = then_body, .else_body = else_body } },
        };
    }

    const Stmt = ast.Stmt;

    fn parseForStmt(self: *Parser) ParseError!ast.Stmt {
        const start = self.advance(); // for
        _ = try self.expect(.l_paren, "expected '(' after 'for'");
        const first = (try self.expect(.ident, "expected loop variable")).slice(self.src);
        var second: ?[]const u8 = null;
        if (self.match(.comma)) {
            second = (try self.expect(.ident, "expected index variable")).slice(self.src);
        }
        _ = try self.expect(.kw_in, "expected 'in' in for loop");
        const range_or_iter = try self.parseExpr(0);
        if (self.match(.dot_dot)) {
            if (second != null) return self.fail(error.UnexpectedToken, "range for loop takes a single iterator");
            const end_expr = try self.parseExpr(0);
            _ = try self.expect(.r_paren, "expected ')'");
            const body = try self.parseBlock();
            return .{
                .span = spanOf(start),
                .kind = .{ .for_range = .{ .iter_name = first, .start = range_or_iter, .end = end_expr, .body = body } },
            };
        }
        _ = try self.expect(.r_paren, "expected ')'");
        const body = try self.parseBlock();
        return .{
            .span = spanOf(start),
            .kind = .{ .for_iter = .{ .item_name = first, .index_name = second, .iterable = range_or_iter, .body = body } },
        };
    }

    fn parseWhileStmt(self: *Parser) ParseError!ast.Stmt {
        const start = self.advance(); // while
        if (!self.profile.isScript()) {
            return self.fail(error.DisallowedInProfile, "'while' loops are disallowed in Contract Z (.cz)");
        }
        _ = try self.expect(.l_paren, "expected '(' after 'while'");
        const cond = try self.parseExpr(0);
        _ = try self.expect(.r_paren, "expected ')'");
        const body = try self.parseBlock();
        return .{
            .span = spanOf(start),
            .kind = .{ .while_stmt = .{ .cond = cond, .body = body } },
        };
    }

    // --- Pratt Expression Parser ---

    fn parseExpr(self: *Parser, min_prec: u8) ParseError!*const ast.Expr {
        var lhs = try self.parsePrefix();

        while (true) {
            // Postfix operations
            if (self.cur.tag == .dot) {
                _ = self.advance();
                const field = try self.expectIdentOrKeyword();
                lhs = try self.allocExpr(lhs.span, .{ .field_access = .{ .obj = lhs, .field = field } });
                continue;
            }
            if (self.cur.tag == .question_dot) {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "'?.' is disallowed in .cz");
                }
                _ = self.advance();
                const field = try self.expectIdentOrKeyword();
                lhs = try self.allocExpr(lhs.span, .{ .opt_field_access = .{ .obj = lhs, .field = field } });
                continue;
            }
            if (self.cur.tag == .l_bracket and self.cur.line == self.prev.line) {
                _ = self.advance();
                const idx = try self.parseExpr(0);
                _ = try self.expect(.r_bracket, "expected ']'");
                lhs = try self.allocExpr(lhs.span, .{ .index_access = .{ .obj = lhs, .index = idx } });
                continue;
            }
            if (self.cur.tag == .l_paren and self.cur.line == self.prev.line) {
                const args = try self.parseArgList();
                lhs = try self.allocExpr(lhs.span, .{ .call = .{ .callee = lhs, .args = args } });
                continue;
            }
            // Named struct literal: `Order { id: 1 }` or `Task.done { id: 1, result: 2 }`
            if (self.cur.tag == .l_brace and self.cur.line == self.prev.line and isStructLiteralTarget(lhs)) {
                const fields = try self.parseStructLiteralFields();
                lhs = try self.allocExpr(lhs.span, .{ .struct_lit = .{ .type_expr = lhs, .fields = fields } });
                continue;
            }

            // Infix orelse / catch
            if (self.cur.tag == .kw_orelse) {
                const prec: u8 = 2;
                if (prec < min_prec) break;
                _ = self.advance();
                const rhs = try self.parseExpr(prec + 1);
                lhs = try self.allocExpr(lhs.span, .{ .orelse_expr = .{ .lhs = lhs, .rhs = rhs } });
                continue;
            }
            if (self.cur.tag == .kw_catch) {
                const prec: u8 = 2;
                if (prec < min_prec) break;
                _ = self.advance();
                var err_binding: ?[]const u8 = null;
                if (self.match(.pipe)) {
                    err_binding = (try self.expect(.ident, "expected catch error binding")).slice(self.src);
                    _ = try self.expect(.pipe, "expected '|'");
                }
                const rhs: ast.MatchBody = if (self.cur.tag == .l_brace)
                    .{ .block = try self.parseBlock() }
                else
                    .{ .expr = try self.parseExpr(prec) };
                lhs = try self.allocExpr(lhs.span, .{ .catch_expr = .{ .lhs = lhs, .err_binding = err_binding, .rhs = rhs } });
                continue;
            }

            // Binary operators
            const bin = binaryOpInfo(self.cur.tag) orelse break;
            if (bin.prec < min_prec) break;
            _ = self.advance();
            const rhs = try self.parseExpr(bin.prec + 1);
            lhs = try self.allocExpr(lhs.span, .{ .binary = .{ .op = bin.op, .lhs = lhs, .rhs = rhs } });
        }

        return lhs;
    }

    fn isStructLiteralTarget(expr: *const ast.Expr) bool {
        return switch (expr.kind) {
            .ident => true,
            .field_access => true,
            else => false,
        };
    }

    fn expectIdentOrKeyword(self: *Parser) ParseError![]const u8 {
        if (self.cur.tag == .ident or isKeywordTag(self.cur.tag)) {
            return self.advance().slice(self.src);
        }
        return self.fail(error.UnexpectedToken, "expected field identifier");
    }

    fn parsePrefix(self: *Parser) ParseError!*const ast.Expr {
        const tok = self.cur;
        switch (tok.tag) {
            .int_lit => {
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .int_lit = tok.slice(self.src) });
            },
            .float_lit => {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "floating-point literals are disallowed in .cz");
                }
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .float_lit = tok.slice(self.src) });
            },
            .kw_true => {
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .bool_lit = true });
            },
            .kw_false => {
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .bool_lit = false });
            },
            .kw_null => {
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .null_lit);
            },
            .kw_undefined => {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "'undefined' is disallowed in .cz");
                }
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .undef_lit);
            },
            .string_lit => {
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .string_lit = tok.slice(self.src) });
            },
            .backtick => return self.parseTemplateString(),
            .ident => {
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .ident = tok.slice(self.src) });
            },
            .kw_import => {
                if (!self.profile.isScript()) {
                    return self.fail(error.UnexpectedToken, "unexpected 'import' in expression");
                }
                _ = self.advance();
                return self.allocExpr(spanOf(tok), .{ .ident = "import" });
            },
            .kw_error => {
                _ = self.advance();
                _ = try self.expect(.dot, "expected '.' after 'error'");
                const name = (try self.expect(.ident, "expected error variant name")).slice(self.src);
                return self.allocExpr(spanOf(tok), .{ .error_val = name });
            },
            .dot => {
                _ = self.advance();
                const name = (try self.expect(.ident, "expected enum/variant literal name")).slice(self.src);
                return self.allocExpr(spanOf(tok), .{ .enum_lit = name });
            },
            .l_paren => {
                _ = self.advance();
                const inner = try self.parseExpr(0);
                _ = try self.expect(.r_paren, "expected ')'");
                return inner;
            },
            .l_bracket => return self.parseArrayLiteral(),
            .l_brace => return self.parseObjectLiteral(),
            .kw_not, .bang => {
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .unary = .{ .op = .not, .operand = operand } });
            },
            .kw_typeof => {
                if (!self.profile.isScript()) return self.fail(error.DisallowedInProfile, "'typeof' is disallowed in .cz");
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .unary = .{ .op = .typeof_op, .operand = operand } });
            },
            .kw_delete => {
                if (!self.profile.isScript()) return self.fail(error.DisallowedInProfile, "'delete' is disallowed in .cz");
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .unary = .{ .op = .delete_op, .operand = operand } });
            },
            .kw_new => {
                if (!self.profile.isScript()) return self.fail(error.DisallowedInProfile, "'new' is disallowed in .cz");
                _ = self.advance();
                const base_tok = try self.expect(.ident, "expected constructor name after 'new'");
                var callee = try self.allocExpr(spanOf(base_tok), .{ .ident = base_tok.slice(self.src) });
                while (self.match(.dot)) {
                    const fld = try self.expectIdentOrKeyword();
                    callee = try self.allocExpr(callee.span, .{ .field_access = .{ .obj = callee, .field = fld } });
                }
                const args = if (self.cur.tag == .l_paren) try self.parseArgList() else &[_]ast.ArrayElem{};
                return self.allocExpr(spanOf(tok), .{ .new_expr = .{ .callee = callee, .args = args } });
            },
            .tilde => {
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .unary = .{ .op = .bit_not, .operand = operand } });
            },
            .minus => {
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .unary = .{ .op = .neg, .operand = operand } });
            },
            .kw_try => {
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .try_expr = operand });
            },
            .kw_await => {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "'await' is disallowed in .cz");
                }
                _ = self.advance();
                const operand = try self.parseExpr(13);
                return self.allocExpr(spanOf(tok), .{ .await_expr = operand });
            },
            .kw_if => return self.parseIfExpr(),
            .kw_match => return self.parseMatchExpr(),
            .kw_fn, .kw_async => return self.parseFnExpr(),
            .lt => {
                if (!self.profile.allowJsx()) {
                    return self.fail(error.DisallowedInProfile, "JSX elements are only allowed in UI Script Z (.xz)");
                }
                const elem = try self.parseJsxElement();
                return self.allocExpr(spanOf(tok), .{ .jsx = elem });
            },
            else => return self.fail(error.UnexpectedToken, "unexpected token in expression"),
        }
    }

    fn parseTemplateString(self: *Parser) ParseError!*const ast.Expr {
        if (!self.profile.isScript()) {
            return self.fail(error.DisallowedInProfile, "template strings are disallowed in .cz");
        }
        const start = self.cur;
        // Current token is backtick; self.lex.pos is right after the opening backtick!
        var parts: std.ArrayList(ast.TemplatePart) = .empty;
        while (true) {
            const chunk = self.lex.readTemplateChunk();
            if (!chunk.terminated) return self.fail(error.UnterminatedTemplate, "unterminated template string");
            if (chunk.raw.len > 0) {
                try parts.append(self.allocator, .{ .text = chunk.raw });
            }
            if (!chunk.has_expr) {
                // Resync parser current token after closing backtick
                self.prev = start;
                self.cur = self.lex.next();
                break;
            }
            // Read expression inside ${ ... }
            self.cur = self.lex.next();
            const expr = try self.parseExpr(0);
            if (self.cur.tag != .r_brace) {
                return self.fail(error.UnexpectedToken, "expected '}' in template interpolation");
            }
            // self.lex.pos is right after '}', so loop directly reads next chunk!
            try parts.append(self.allocator, .{ .expr = expr });
        }
        return self.allocExpr(spanOf(start), .{ .template_lit = parts.items });
    }

    fn parseArrayLiteral(self: *Parser) ParseError!*const ast.Expr {
        const start = self.advance(); // [
        var elems: std.ArrayList(ast.ArrayElem) = .empty;
        while (self.cur.tag != .r_bracket and self.cur.tag != .eof) {
            if (self.match(.dot_dot_dot)) {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "spread syntax is disallowed in .cz");
                }
                try elems.append(self.allocator, .{ .spread = try self.parseExpr(0) });
            } else {
                try elems.append(self.allocator, .{ .expr = try self.parseExpr(0) });
            }
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_bracket, "expected ']'");
        return self.allocExpr(spanOf(start), .{ .array_lit = elems.items });
    }

    fn parseObjectLiteral(self: *Parser) ParseError!*const ast.Expr {
        if (!self.profile.isScript()) {
            return self.fail(error.DisallowedInProfile, "anonymous object literals require a type name in .cz");
        }
        const start = self.advance(); // {
        var fields: std.ArrayList(ast.ObjectField) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            if (self.match(.dot_dot_dot)) {
                try fields.append(self.allocator, .{ .spread = try self.parseExpr(0) });
            } else if (self.cur.tag == .string_lit) {
                const key = self.advance().slice(self.src);
                _ = try self.expect(.colon, "expected ':'");
                const val = try self.parseExpr(0);
                try fields.append(self.allocator, .{ .pair = .{ .key = key, .is_string_key = true, .value = val } });
            } else {
                const key = try self.expectIdentOrKeyword();
                if (self.match(.colon)) {
                    const val = try self.parseExpr(0);
                    try fields.append(self.allocator, .{ .pair = .{ .key = key, .is_string_key = false, .value = val } });
                } else {
                    try fields.append(self.allocator, .{ .shorthand = key });
                }
            }
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return self.allocExpr(spanOf(start), .{ .object_lit = fields.items });
    }

    fn parseStructLiteralFields(self: *Parser) ParseError![]const ast.StructFieldInit {
        _ = try self.expect(.l_brace, "expected '{'");
        var fields: std.ArrayList(ast.StructFieldInit) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            const fname = try self.expectIdentOrKeyword();
            _ = try self.expect(.colon, "expected ':' in struct literal");
            const val = try self.parseExpr(0);
            try fields.append(self.allocator, .{ .name = fname, .value = val });
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return fields.items;
    }

    fn parseArgList(self: *Parser) ParseError![]const ast.ArrayElem {
        _ = try self.expect(.l_paren, "expected '('");
        var args: std.ArrayList(ast.ArrayElem) = .empty;
        while (self.cur.tag != .r_paren and self.cur.tag != .eof) {
            if (self.match(.dot_dot_dot)) {
                if (!self.profile.isScript()) {
                    return self.fail(error.DisallowedInProfile, "spread arguments are disallowed in .cz");
                }
                try args.append(self.allocator, .{ .spread = try self.parseExpr(0) });
            } else {
                try args.append(self.allocator, .{ .expr = try self.parseExpr(0) });
            }
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_paren, "expected ')'");
        return args.items;
    }

    fn parseIfExpr(self: *Parser) ParseError!*const ast.Expr {
        const start = self.advance(); // if
        _ = try self.expect(.l_paren, "expected '(' after 'if'");
        const cond = try self.parseExpr(0);
        _ = try self.expect(.r_paren, "expected ')'");
        const then_expr = try self.parseExpr(0);
        _ = try self.expect(.kw_else, "expected 'else' in if-expression");
        const else_expr = try self.parseExpr(0);
        return self.allocExpr(spanOf(start), .{ .if_expr = .{
            .cond = cond,
            .then_expr = then_expr,
            .else_expr = else_expr,
        } });
    }

    fn parseMatchExpr(self: *Parser) ParseError!*const ast.Expr {
        const start = self.advance(); // match
        _ = try self.expect(.l_paren, "expected '(' after 'match'");
        const subject = try self.parseExpr(0);
        _ = try self.expect(.r_paren, "expected ')'");
        _ = try self.expect(.l_brace, "expected '{'");

        var arms: std.ArrayList(ast.MatchArm) = .empty;
        while (self.cur.tag != .r_brace and self.cur.tag != .eof) {
            const pattern = try self.parseMatchPattern();
            _ = try self.expect(.fat_arrow, "expected '=>' in match arm");
            const body: ast.MatchBody = if (self.cur.tag == .l_brace)
                .{ .block = try self.parseBlock() }
            else
                .{ .expr = try self.parseExpr(0) };
            try arms.append(self.allocator, .{ .pattern = pattern, .body = body });
            if (body == .expr) {
                if (self.cur.tag != .r_brace) {
                    _ = try self.expect(.comma, "expected ',' after match expression arm");
                }
            } else {
                _ = self.match(.comma);
            }
        }
        _ = try self.expect(.r_brace, "expected '}'");
        return self.allocExpr(spanOf(start), .{ .match_expr = .{ .subject = subject, .arms = arms.items } });
    }

    fn parseMatchPattern(self: *Parser) ParseError!ast.MatchPattern {
        switch (self.cur.tag) {
            .kw_else => {
                _ = self.advance();
                return .wildcard_else;
            },
            .kw_null => {
                _ = self.advance();
                return .null_lit;
            },
            .kw_true => {
                _ = self.advance();
                return .{ .bool_lit = true };
            },
            .kw_false => {
                _ = self.advance();
                return .{ .bool_lit = false };
            },
            .int_lit => return .{ .int_lit = self.advance().slice(self.src) },
            .string_lit => return .{ .string_lit = self.advance().slice(self.src) },
            .dot => {
                _ = self.advance();
                const vname = (try self.expect(.ident, "expected variant name")).slice(self.src);
                var binding: ?[]const u8 = null;
                if (self.match(.l_paren)) {
                    binding = (try self.expect(.ident, "expected variant payload binding")).slice(self.src);
                    _ = try self.expect(.r_paren, "expected ')'");
                }
                return .{ .variant = .{ .name = vname, .binding = binding } };
            },
            .l_paren => {
                _ = self.advance();
                const b = (try self.expect(.ident, "expected optional binding name")).slice(self.src);
                _ = try self.expect(.r_paren, "expected ')'");
                return .{ .opt_binding = b };
            },
            .ident => return .{ .ident = self.advance().slice(self.src) },
            else => return self.fail(error.UnexpectedToken, "expected match pattern"),
        }
    }

    fn parseFnExpr(self: *Parser) ParseError!*const ast.Expr {
        if (!self.profile.isScript()) {
            return self.fail(error.DisallowedInProfile, "anonymous functions are disallowed in .cz");
        }
        const start = self.cur;
        const is_async = self.match(.kw_async);
        _ = try self.expect(.kw_fn, "expected 'fn'");
        const params = try self.parseParamList();
        var ret_ty: ?*const ast.TypeExpr = null;
        if (self.cur.tag != .l_brace and self.cur.tag != .fat_arrow) {
            ret_ty = try self.parseType();
        }
        const body: ast.MatchBody = if (self.match(.fat_arrow))
            .{ .expr = try self.parseExpr(0) }
        else
            .{ .block = try self.parseBlock() };
        return self.allocExpr(spanOf(start), .{ .fn_expr = .{
            .is_async = is_async,
            .params = params,
            .ret_ty = ret_ty,
            .body = body,
        } });
    }

    // --- JSX Parser (only for .xz) ---

    fn parseJsxElement(self: *Parser) ParseError!ast.JsxElement {
        // cur is '<', self.lex.pos is right after '<'
        // Check for fragment '<>'
        const after_lt = self.lex.save();
        const peek_tok = self.lex.next();
        if (peek_tok.tag == .gt) {
            // Fragment <> ... </>
            const children = try self.parseJsxChildren(null);
            return .{ .tag = null, .attrs = &.{}, .children = children };
        }
        self.lex.restore(after_lt);

        // Parse tag name (ident or Member.Sub)
        self.cur = self.lex.next();
        const tag_name = try self.parseJsxTagName();

        // Parse attributes until '>' or '/>'
        var attrs: std.ArrayList(ast.JsxAttr) = .empty;
        var self_closing = false;
        while (true) {
            self.lex.skipWhitespaceAndComments();
            if (self.lex.pos >= self.src.len) {
                return self.fail(error.UnexpectedToken, "unterminated JSX opening tag");
            }
            const ch = self.src[self.lex.pos];
            if (ch == '>') {
                self.lex.pos += 1;
                self.lex.col += 1;
                break;
            }
            if (ch == '/' and self.lex.pos + 1 < self.src.len and self.src[self.lex.pos + 1] == '>') {
                self.lex.pos += 2;
                self.lex.col += 2;
                self_closing = true;
                break;
            }
            if (ch == '{') {
                // Spread attribute {...expr}
                self.cur = self.lex.next(); // {
                _ = try self.expect(.l_brace, "expected '{'");
                _ = try self.expect(.dot_dot_dot, "expected '...' in JSX spread attribute");
                const spread_expr = try self.parseExpr(0);
                if (self.cur.tag != .r_brace) {
                    return self.fail(error.UnexpectedToken, "expected '}' after JSX spread attribute");
                }
                // self.lex.pos is right after '}'!
                try attrs.append(self.allocator, .{ .spread = spread_expr });
                continue;
            }
            const attr_tok = self.lex.readJsxAttrName() orelse {
                return self.fail(error.UnexpectedToken, "expected JSX attribute name");
            };
            self.lex.skipWhitespaceAndComments();
            var val: ast.JsxAttrValue = .bool_true;
            if (self.lex.pos < self.src.len and self.src[self.lex.pos] == '=') {
                self.lex.pos += 1;
                self.lex.col += 1;
                self.cur = self.lex.next();
                if (self.cur.tag == .string_lit) {
                    val = .{ .string = self.cur.slice(self.src) };
                    // self.lex.pos is right after closing quote!
                } else if (self.cur.tag == .l_brace) {
                    self.cur = self.lex.next();
                    const e = try self.parseExpr(0);
                    if (self.cur.tag != .r_brace) {
                        return self.fail(error.UnexpectedToken, "expected '}' in JSX attribute");
                    }
                    // self.lex.pos is right after '}'!
                    val = .{ .expr = e };
                } else {
                    return self.fail(error.UnexpectedToken, "expected string or '{expr}' for JSX attribute");
                }
            }
            try attrs.append(self.allocator, .{ .named = .{ .name = attr_tok.slice(self.src), .value = val } });
        }

        if (self_closing) {
            self.prev = self.cur;
            self.cur = self.lex.next();
            return .{ .tag = tag_name, .attrs = attrs.items, .children = &.{} };
        }

        const children = try self.parseJsxChildren(tag_name);
        return .{ .tag = tag_name, .attrs = attrs.items, .children = children };
    }

    fn parseJsxTagName(self: *Parser) ParseError![]const u8 {
        const first = try self.expect(.ident, "expected JSX tag name");
        const start = first.start;
        var end = first.end;
        // Note: self.cur is already advanced past first, but for JSX attributes we need
        // lex.pos to sit right after the tag name! So save before advancing when checking '.'.
        // Wait: self.expect already advanced self.cur to the token AFTER first!
        // Let's handle member tag names cleanly by rewinding to `end` and scanning `.ident` directly on lex.
        self.lex.pos = end;
        while (self.lex.pos < self.src.len and self.src[self.lex.pos] == '.') {
            self.lex.pos += 1;
            self.lex.col += 1;
            const part = self.lex.next();
            if (part.tag != .ident) return self.fail(error.UnexpectedToken, "expected JSX member identifier");
            end = part.end;
        }
        return self.src[start..end];
    }

    fn parseJsxChildren(self: *Parser, expected_tag: ?[]const u8) ParseError![]const ast.JsxChild {
        var children: std.ArrayList(ast.JsxChild) = .empty;
        while (self.lex.pos < self.src.len) {
            const c = self.src[self.lex.pos];
            if (c == '<') {
                if (self.lex.pos + 1 < self.src.len and self.src[self.lex.pos + 1] == '/') {
                    // Closing tag </Tag> or </>
                    self.lex.pos += 2;
                    self.lex.col += 2;
                    self.lex.skipWhitespaceAndComments();
                    if (expected_tag) |exp| {
                        self.cur = self.lex.next();
                        const close_name = try self.parseJsxTagName();
                        if (!std.mem.eql(u8, close_name, exp)) {
                            return self.fail(error.MismatchedJsxTag, "mismatched JSX closing tag");
                        }
                        self.lex.skipWhitespaceAndComments();
                    }
                    if (self.lex.pos >= self.src.len or self.src[self.lex.pos] != '>') {
                        return self.fail(error.UnexpectedToken, "expected '>' in JSX closing tag");
                    }
                    self.lex.pos += 1;
                    self.lex.col += 1;
                    // Resync parser cur to token after closing tag
                    self.prev = self.cur;
                    self.cur = self.lex.next();
                    return children.items;
                }
                // Nested JSX element: consume '<' and recurse
                self.lex.pos += 1;
                self.lex.col += 1;
                const child_elem = try self.parseJsxElement();
                // parseJsxElement synced self.cur to the token AFTER child_elem,
                // so rewind self.lex.pos to self.cur.start to continue scanning JSX children!
                self.lex.pos = self.cur.start;
                self.lex.line = self.cur.line;
                self.lex.col = self.cur.col;
                try children.append(self.allocator, .{ .elem = child_elem });
            } else if (c == '{') {
                self.lex.pos += 1;
                self.lex.col += 1;
                self.cur = self.lex.next();
                if (self.cur.tag != .r_brace) {
                    const expr = try self.parseExpr(0);
                    if (self.cur.tag != .r_brace) {
                        return self.fail(error.UnexpectedToken, "expected '}' in JSX child expression");
                    }
                    try children.append(self.allocator, .{ .expr = expr });
                }
                // self.lex.pos is right after '}'!
            } else {
                const raw = self.lex.readJsxText();
                const trimmed = std.mem.trim(u8, raw, " \t\r\n");
                if (trimmed.len > 0) {
                    const lead_len = @intFromPtr(trimmed.ptr) - @intFromPtr(raw.ptr);
                    const trail_start = lead_len + trimmed.len;
                    const lead = raw[0..lead_len];
                    const trail = raw[trail_start..];
                    const keep_lead = lead.len > 0 and std.mem.indexOfScalar(u8, lead, '\n') == null;
                    const keep_trail = trail.len > 0 and std.mem.indexOfScalar(u8, trail, '\n') == null;
                    if (keep_lead or keep_trail) {
                        var buf: std.ArrayList(u8) = .empty;
                        if (keep_lead) try buf.append(self.allocator, ' ');
                        try buf.appendSlice(self.allocator, trimmed);
                        if (keep_trail) try buf.append(self.allocator, ' ');
                        try children.append(self.allocator, .{ .text = buf.items });
                    } else {
                        try children.append(self.allocator, .{ .text = trimmed });
                    }
                } else if (raw.len > 0 and std.mem.indexOfScalar(u8, raw, '\n') == null) {
                    try children.append(self.allocator, .{ .text = " " });
                }
            }
        }
        return self.fail(error.UnexpectedToken, "unterminated JSX element");
    }
};

fn assignOpFromTag(tag: Tag) ?ast.AssignOp {
    return switch (tag) {
        .assign => .assign,
        .plus_assign => .add_assign,
        .minus_assign => .sub_assign,
        .star_assign => .mul_assign,
        .slash_assign => .div_assign,
        .percent_assign => .mod_assign,
        .amp_assign => .and_assign,
        .pipe_assign => .or_assign,
        .caret_assign => .xor_assign,
        .shl_assign => .shl_assign,
        .shr_assign => .shr_assign,
        else => null,
    };
}

const BinInfo = struct { op: ast.BinaryOp, prec: u8 };

fn binaryOpInfo(tag: Tag) ?BinInfo {
    return switch (tag) {
        .kw_or => .{ .op = .or_op, .prec = 3 },
        .kw_and => .{ .op = .and_op, .prec = 4 },
        .eq_eq => .{ .op = .eq, .prec = 5 },
        .bang_eq => .{ .op = .ne, .prec = 5 },
        .lt => .{ .op = .lt, .prec = 6 },
        .lt_eq => .{ .op = .le, .prec = 6 },
        .gt => .{ .op = .gt, .prec = 6 },
        .gt_eq => .{ .op = .ge, .prec = 6 },
        .pipe => .{ .op = .bit_or, .prec = 7 },
        .caret => .{ .op = .bit_xor, .prec = 8 },
        .amp => .{ .op = .bit_and, .prec = 9 },
        .shl => .{ .op = .shl, .prec = 10 },
        .shr => .{ .op = .shr, .prec = 10 },
        .plus => .{ .op = .add, .prec = 11 },
        .minus => .{ .op = .sub, .prec = 11 },
        .plus_plus => .{ .op = .concat, .prec = 11 },
        .star => .{ .op = .mul, .prec = 12 },
        .slash => .{ .op = .div, .prec = 12 },
        .percent => .{ .op = .mod, .prec = 12 },
        else => null,
    };
}

fn isKeywordTag(tag: Tag) bool {
    return @intFromEnum(tag) >= @intFromEnum(Tag.kw_fn) and @intFromEnum(tag) <= @intFromEnum(Tag.kw_delete);
}
