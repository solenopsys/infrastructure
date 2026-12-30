const std = @import("std");

pub const Tag = enum {
    eof,
    invalid,

    // Identifiers & literals
    ident,
    int_lit,
    float_lit,
    string_lit,

    // Keywords (Zig-first style)
    kw_fn,
    kw_const,
    kw_var,
    kw_pub,
    kw_type,
    kw_enum,
    kw_union,
    kw_error,
    kw_import,
    kw_from,
    kw_as,
    kw_if,
    kw_else,
    kw_match,
    kw_for,
    kw_in,
    kw_while,
    kw_break,
    kw_continue,
    kw_return,
    kw_try,
    kw_catch,
    kw_orelse,
    kw_and,
    kw_or,
    kw_not,
    kw_true,
    kw_false,
    kw_null,
    kw_undefined,
    kw_async,
    kw_await,
    kw_throw,
    kw_finally,
    kw_new,
    kw_typeof,
    kw_delete,

    // Punctuation & operators
    l_paren,
    r_paren,
    l_bracket,
    r_bracket,
    l_brace,
    r_brace,
    comma,
    colon,
    semicolon,
    dot,
    dot_dot,
    dot_dot_dot,
    question,
    question_dot,
    fat_arrow, // =>
    backtick, // `

    assign, // =
    plus_assign, // +=
    minus_assign, // -=
    star_assign, // *=
    slash_assign, // /=
    percent_assign, // %=
    amp_assign, // &=
    pipe_assign, // |=
    caret_assign, // ^=
    shl_assign, // <<=
    shr_assign, // >>=

    eq_eq, // ==
    bang_eq, // !=
    lt, // <
    lt_eq, // <=
    gt, // >
    gt_eq, // >=

    plus, // +
    plus_plus, // ++
    minus, // -
    star, // *
    slash, // /
    percent, // %
    amp, // &
    pipe, // |
    caret, // ^
    shl, // <<
    shr, // >>
    bang, // !
    tilde, // ~
};

pub const Token = struct {
    tag: Tag,
    start: u32,
    end: u32,
    line: u32,
    col: u32,

    pub fn slice(self: Token, src: []const u8) []const u8 {
        return src[self.start..self.end];
    }
};

pub const Lexer = struct {
    src: []const u8,
    pos: u32 = 0,
    line: u32 = 1,
    col: u32 = 1,

    pub fn init(src: []const u8) Lexer {
        return .{ .src = src };
    }

    pub fn save(self: *const Lexer) Lexer {
        return self.*;
    }

    pub fn restore(self: *Lexer, state: Lexer) void {
        self.* = state;
    }

    fn peek(self: *const Lexer) u8 {
        if (self.pos >= self.src.len) return 0;
        return self.src[self.pos];
    }

    fn peekAt(self: *const Lexer, offset: u32) u8 {
        const idx = self.pos + offset;
        if (idx >= self.src.len) return 0;
        return self.src[idx];
    }

    fn advance(self: *Lexer) u8 {
        if (self.pos >= self.src.len) return 0;
        const c = self.src[self.pos];
        self.pos += 1;
        if (c == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        return c;
    }

    pub fn skipWhitespaceAndComments(self: *Lexer) void {
        while (self.pos < self.src.len) {
            const c = self.peek();
            if (c == ' ' or c == '\t' or c == '\r' or c == '\n') {
                _ = self.advance();
            } else if (c == '/' and self.peekAt(1) == '/') {
                while (self.pos < self.src.len and self.peek() != '\n') {
                    _ = self.advance();
                }
            } else if (c == '/' and self.peekAt(1) == '*') {
                _ = self.advance();
                _ = self.advance();
                while (self.pos < self.src.len) {
                    if (self.peek() == '*' and self.peekAt(1) == '/') {
                        _ = self.advance();
                        _ = self.advance();
                        break;
                    }
                    _ = self.advance();
                }
            } else {
                break;
            }
        }
    }

    pub fn next(self: *Lexer) Token {
        self.skipWhitespaceAndComments();
        const start = self.pos;
        const line = self.line;
        const col = self.col;

        if (self.pos >= self.src.len) {
            return .{ .tag = .eof, .start = start, .end = start, .line = line, .col = col };
        }

        const c = self.advance();

        if (isIdentStart(c)) {
            while (self.pos < self.src.len and isIdentContinue(self.peek())) {
                _ = self.advance();
            }
            const text = self.src[start..self.pos];
            return .{ .tag = keywordOrIdent(text), .start = start, .end = self.pos, .line = line, .col = col };
        }

        if (c >= '0' and c <= '9') {
            var is_float = false;
            if (c == '0' and (self.peek() == 'x' or self.peek() == 'X')) {
                _ = self.advance();
                while (self.pos < self.src.len and (isHexDigit(self.peek()) or self.peek() == '_')) {
                    _ = self.advance();
                }
            } else if (c == '0' and (self.peek() == 'b' or self.peek() == 'B')) {
                _ = self.advance();
                while (self.pos < self.src.len and (self.peek() == '0' or self.peek() == '1' or self.peek() == '_')) {
                    _ = self.advance();
                }
            } else {
                while (self.pos < self.src.len and ((self.peek() >= '0' and self.peek() <= '9') or self.peek() == '_')) {
                    _ = self.advance();
                }
                if (self.peek() == '.' and self.peekAt(1) >= '0' and self.peekAt(1) <= '9') {
                    is_float = true;
                    _ = self.advance();
                    while (self.pos < self.src.len and ((self.peek() >= '0' and self.peek() <= '9') or self.peek() == '_')) {
                        _ = self.advance();
                    }
                    if (self.peek() == 'e' or self.peek() == 'E') {
                        _ = self.advance();
                        if (self.peek() == '+' or self.peek() == '-') _ = self.advance();
                        while (self.pos < self.src.len and (self.peek() >= '0' and self.peek() <= '9')) {
                            _ = self.advance();
                        }
                    }
                }
            }
            return .{
                .tag = if (is_float) .float_lit else .int_lit,
                .start = start,
                .end = self.pos,
                .line = line,
                .col = col,
            };
        }

        if (c == '"') {
            while (self.pos < self.src.len) {
                const ch = self.advance();
                if (ch == '\\') {
                    if (self.pos < self.src.len) _ = self.advance();
                } else if (ch == '"') {
                    return .{ .tag = .string_lit, .start = start, .end = self.pos, .line = line, .col = col };
                } else if (ch == '\n') {
                    return .{ .tag = .invalid, .start = start, .end = self.pos, .line = line, .col = col };
                }
            }
            return .{ .tag = .invalid, .start = start, .end = self.pos, .line = line, .col = col };
        }

        const tag: Tag = switch (c) {
            '(' => .l_paren,
            ')' => .r_paren,
            '[' => .l_bracket,
            ']' => .r_bracket,
            '{' => .l_brace,
            '}' => .r_brace,
            ',' => .comma,
            ':' => .colon,
            ';' => .semicolon,
            '~' => .tilde,
            '`' => .backtick,
            '.' => blk: {
                if (self.peek() == '.') {
                    _ = self.advance();
                    if (self.peek() == '.') {
                        _ = self.advance();
                        break :blk .dot_dot_dot;
                    }
                    break :blk .dot_dot;
                }
                break :blk .dot;
            },
            '?' => blk: {
                if (self.peek() == '.') {
                    _ = self.advance();
                    break :blk .question_dot;
                }
                break :blk .question;
            },
            '=' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .eq_eq;
                }
                if (self.peek() == '>') {
                    _ = self.advance();
                    break :blk .fat_arrow;
                }
                break :blk .assign;
            },
            '!' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .bang_eq;
                }
                break :blk .bang;
            },
            '<' => blk: {
                if (self.peek() == '<') {
                    _ = self.advance();
                    if (self.peek() == '=') {
                        _ = self.advance();
                        break :blk .shl_assign;
                    }
                    break :blk .shl;
                }
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .lt_eq;
                }
                break :blk .lt;
            },
            '>' => blk: {
                if (self.peek() == '>') {
                    _ = self.advance();
                    if (self.peek() == '=') {
                        _ = self.advance();
                        break :blk .shr_assign;
                    }
                    break :blk .shr;
                }
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .gt_eq;
                }
                break :blk .gt;
            },
            '+' => blk: {
                if (self.peek() == '+') {
                    _ = self.advance();
                    break :blk .plus_plus;
                }
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .plus_assign;
                }
                break :blk .plus;
            },
            '-' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .minus_assign;
                }
                break :blk .minus;
            },
            '*' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .star_assign;
                }
                break :blk .star;
            },
            '/' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .slash_assign;
                }
                break :blk .slash;
            },
            '%' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .percent_assign;
                }
                break :blk .percent;
            },
            '&' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .amp_assign;
                }
                break :blk .amp;
            },
            '|' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .pipe_assign;
                }
                break :blk .pipe;
            },
            '^' => blk: {
                if (self.peek() == '=') {
                    _ = self.advance();
                    break :blk .caret_assign;
                }
                break :blk .caret;
            },
            else => .invalid,
        };

        return .{ .tag = tag, .start = start, .end = self.pos, .line = line, .col = col };
    }

    /// Reads template string literal text until `` ` `` or `${`.
    /// Returns the raw slice and whether it ended at `${` (true) or `` ` `` (false).
    pub const TemplateChunk = struct {
        raw: []const u8,
        has_expr: bool,
        terminated: bool,
    };

    pub fn readTemplateChunk(self: *Lexer) TemplateChunk {
        const start = self.pos;
        while (self.pos < self.src.len) {
            const c = self.peek();
            if (c == '\\') {
                _ = self.advance();
                if (self.pos < self.src.len) _ = self.advance();
            } else if (c == '`') {
                const raw = self.src[start..self.pos];
                _ = self.advance();
                return .{ .raw = raw, .has_expr = false, .terminated = true };
            } else if (c == '$' and self.peekAt(1) == '{') {
                const raw = self.src[start..self.pos];
                _ = self.advance();
                _ = self.advance();
                return .{ .raw = raw, .has_expr = true, .terminated = true };
            } else {
                _ = self.advance();
            }
        }
        return .{ .raw = self.src[start..self.pos], .has_expr = false, .terminated = false };
    }

    /// Reads a JSX attribute name (allowing `-`, e.g. `data-id`, `aria-label`).
    pub fn readJsxAttrName(self: *Lexer) ?Token {
        self.skipWhitespaceAndComments();
        const start = self.pos;
        const line = self.line;
        const col = self.col;
        if (self.pos >= self.src.len or !isIdentStart(self.peek())) return null;
        _ = self.advance();
        while (self.pos < self.src.len and (isIdentContinue(self.peek()) or self.peek() == '-')) {
            _ = self.advance();
        }
        return .{ .tag = .ident, .start = start, .end = self.pos, .line = line, .col = col };
    }

    /// Reads JSX child text up to `<` or `{`.
    pub fn readJsxText(self: *Lexer) []const u8 {
        const start = self.pos;
        while (self.pos < self.src.len) {
            const c = self.peek();
            if (c == '<' or c == '{') break;
            _ = self.advance();
        }
        return self.src[start..self.pos];
    }
};

fn isIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_' or c == '$';
}

fn isIdentContinue(c: u8) bool {
    return isIdentStart(c) or (c >= '0' and c <= '9');
}

fn isHexDigit(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
}

fn keywordOrIdent(text: []const u8) Tag {
    const map = std.StaticStringMap(Tag).initComptime(.{
        .{ "fn", .kw_fn },
        .{ "const", .kw_const },
        .{ "var", .kw_var },
        .{ "pub", .kw_pub },
        .{ "type", .kw_type },
        .{ "enum", .kw_enum },
        .{ "union", .kw_union },
        .{ "error", .kw_error },
        .{ "import", .kw_import },
        .{ "from", .kw_from },
        .{ "as", .kw_as },
        .{ "if", .kw_if },
        .{ "else", .kw_else },
        .{ "match", .kw_match },
        .{ "for", .kw_for },
        .{ "in", .kw_in },
        .{ "while", .kw_while },
        .{ "break", .kw_break },
        .{ "continue", .kw_continue },
        .{ "return", .kw_return },
        .{ "try", .kw_try },
        .{ "catch", .kw_catch },
        .{ "orelse", .kw_orelse },
        .{ "and", .kw_and },
        .{ "or", .kw_or },
        .{ "not", .kw_not },
        .{ "true", .kw_true },
        .{ "false", .kw_false },
        .{ "null", .kw_null },
        .{ "undefined", .kw_undefined },
        .{ "async", .kw_async },
        .{ "await", .kw_await },
        .{ "throw", .kw_throw },
        .{ "finally", .kw_finally },
        .{ "new", .kw_new },
        .{ "typeof", .kw_typeof },
        .{ "delete", .kw_delete },
    });
    return map.get(text) orelse .ident;
}
