const std = @import("std");

pub const TokenIndex = enum(u32) {
    _,

    pub fn idx(self: TokenIndex) usize {
        return @intFromEnum(self);
    }
};

pub const Token = struct {
    tag: Tag,
    start: u32,
    len: u32,
    newline_before: bool,

    pub const Tag = enum(u8) {
        eof,
        invalid,

        ident,
        int_lit,
        str_lit,

        // Keywords
        kw_import,
        kw_export,
        kw_from,
        kw_type,
        kw_function,
        kw_const,
        kw_let,
        kw_if,
        kw_else,
        kw_match,
        kw_for,
        kw_in,
        kw_return,
        kw_break,
        kw_continue,
        kw_true,
        kw_false,
        kw_null,

        // Delimiters & punctuation
        l_paren,
        r_paren,
        l_brace,
        r_brace,
        l_bracket,
        r_bracket,
        comma,
        colon,
        dot,
        dot_dot,
        fat_arrow,

        // Operators
        plus,
        minus,
        star,
        slash,
        percent,
        bang,
        tilde,
        amp,
        caret,
        pipe,
        shl,
        shr,
        lt,
        le,
        gt,
        ge,
        eq_eq,
        bang_eq,
        amp_amp,
        pipe_pipe,
        eq,
        plus_eq,
        minus_eq,

        pub fn symbol(self: Tag) []const u8 {
            return switch (self) {
                .eof => "<eof>",
                .invalid => "<invalid>",
                .ident => "<ident>",
                .int_lit => "<int>",
                .str_lit => "<string>",
                .kw_import => "import",
                .kw_export => "export",
                .kw_from => "from",
                .kw_type => "type",
                .kw_function => "function",
                .kw_const => "const",
                .kw_let => "let",
                .kw_if => "if",
                .kw_else => "else",
                .kw_match => "match",
                .kw_for => "for",
                .kw_in => "in",
                .kw_return => "return",
                .kw_break => "break",
                .kw_continue => "continue",
                .kw_true => "true",
                .kw_false => "false",
                .kw_null => "null",
                .l_paren => "(",
                .r_paren => ")",
                .l_brace => "{",
                .r_brace => "}",
                .l_bracket => "[",
                .r_bracket => "]",
                .comma => ",",
                .colon => ":",
                .dot => ".",
                .dot_dot => "..",
                .fat_arrow => "=>",
                .plus => "+",
                .minus => "-",
                .star => "*",
                .slash => "/",
                .percent => "%",
                .bang => "!",
                .tilde => "~",
                .amp => "&",
                .caret => "^",
                .pipe => "|",
                .shl => "<<",
                .shr => ">>",
                .lt => "<",
                .le => "<=",
                .gt => ">",
                .ge => ">=",
                .eq_eq => "==",
                .bang_eq => "!=",
                .amp_amp => "&&",
                .pipe_pipe => "||",
                .eq => "=",
                .plus_eq => "+=",
                .minus_eq => "-=",
            };
        }
    };

    pub fn slice(self: Token, source: []const u8) []const u8 {
        return source[self.start .. self.start + self.len];
    }
};

pub const keywords = std.StaticStringMap(Token.Tag).initComptime(.{
    .{ "import", .kw_import },
    .{ "export", .kw_export },
    .{ "from", .kw_from },
    .{ "type", .kw_type },
    .{ "function", .kw_function },
    .{ "const", .kw_const },
    .{ "let", .kw_let },
    .{ "if", .kw_if },
    .{ "else", .kw_else },
    .{ "match", .kw_match },
    .{ "for", .kw_for },
    .{ "in", .kw_in },
    .{ "return", .kw_return },
    .{ "break", .kw_break },
    .{ "continue", .kw_continue },
    .{ "true", .kw_true },
    .{ "false", .kw_false },
    .{ "null", .kw_null },
});

pub const Lexer = struct {
    source: []const u8,
    index: usize = 0,

    pub fn init(source: []const u8) Lexer {
        return .{ .source = source };
    }

    pub fn next(self: *Lexer) Token {
        var newline_before = false;

        // Skip whitespace and `//` line comments.
        while (self.index < self.source.len) {
            const c = self.source[self.index];
            switch (c) {
                ' ', '\t', '\r' => {
                    self.index += 1;
                },
                '\n' => {
                    newline_before = true;
                    self.index += 1;
                },
                '/' => {
                    if (self.index + 1 < self.source.len and self.source[self.index + 1] == '/') {
                        self.index += 2;
                        while (self.index < self.source.len and self.source[self.index] != '\n') {
                            self.index += 1;
                        }
                    } else {
                        break;
                    }
                },
                else => break,
            }
        }

        const start: u32 = @intCast(self.index);
        if (self.index >= self.source.len) {
            return .{
                .tag = .eof,
                .start = start,
                .len = 0,
                .newline_before = newline_before,
            };
        }

        const c = self.source[self.index];

        // Identifiers and keywords.
        if (isIdentStart(c)) {
            self.index += 1;
            while (self.index < self.source.len and isIdentContinue(self.source[self.index])) {
                self.index += 1;
            }
            const text = self.source[start..self.index];
            const tag = keywords.get(text) orelse .ident;
            return .{
                .tag = tag,
                .start = start,
                .len = @intCast(self.index - start),
                .newline_before = newline_before,
            };
        }

        // Integer literals: decimal, 0x..., 0b...
        if (isDigit(c)) {
            const tag = self.scanInteger();
            return .{
                .tag = tag,
                .start = start,
                .len = @intCast(self.index - start),
                .newline_before = newline_before,
            };
        }

        // String literals: "..."
        if (c == '"') {
            const tag = self.scanString();
            return .{
                .tag = tag,
                .start = start,
                .len = @intCast(self.index - start),
                .newline_before = newline_before,
            };
        }

        // Punctuation and operators.
        self.index += 1;
        const tag: Token.Tag = switch (c) {
            '(' => .l_paren,
            ')' => .r_paren,
            '{' => .l_brace,
            '}' => .r_brace,
            '[' => .l_bracket,
            ']' => .r_bracket,
            ',' => .comma,
            ':' => .colon,
            '*' => .star,
            '/' => .slash,
            '%' => .percent,
            '~' => .tilde,
            '^' => .caret,
            '.' => if (self.matchChar('.')) .dot_dot else .dot,
            '+' => if (self.matchChar('=')) .plus_eq else .plus,
            '-' => if (self.matchChar('=')) .minus_eq else .minus,
            '!' => if (self.matchChar('=')) .bang_eq else .bang,
            '=' => if (self.matchChar('=')) .eq_eq else if (self.matchChar('>')) .fat_arrow else .eq,
            '<' => if (self.matchChar('<')) .shl else if (self.matchChar('=')) .le else .lt,
            '>' => if (self.matchChar('>')) .shr else if (self.matchChar('=')) .ge else .gt,
            '&' => if (self.matchChar('&')) .amp_amp else .amp,
            '|' => if (self.matchChar('|')) .pipe_pipe else .pipe,
            else => .invalid,
        };

        return .{
            .tag = tag,
            .start = start,
            .len = @intCast(self.index - start),
            .newline_before = newline_before,
        };
    }

    fn matchChar(self: *Lexer, expected: u8) bool {
        if (self.index < self.source.len and self.source[self.index] == expected) {
            self.index += 1;
            return true;
        }
        return false;
    }

    fn scanInteger(self: *Lexer) Token.Tag {
        const start = self.index;
        var valid = true;

        if (self.source[self.index] == '0' and self.index + 1 < self.source.len) {
            const prefix = self.source[self.index + 1];
            if (prefix == 'x' or prefix == 'X') {
                self.index += 2;
                const digits_start = self.index;
                while (self.index < self.source.len and isHexDigit(self.source[self.index])) {
                    self.index += 1;
                }
                if (self.index == digits_start) valid = false;
            } else if (prefix == 'b' or prefix == 'B') {
                self.index += 2;
                const digits_start = self.index;
                while (self.index < self.source.len and (self.source[self.index] == '0' or self.source[self.index] == '1')) {
                    self.index += 1;
                }
                if (self.index == digits_start) valid = false;
            } else {
                self.index += 1;
                while (self.index < self.source.len and isDigit(self.source[self.index])) {
                    self.index += 1;
                }
            }
        } else {
            self.index += 1;
            while (self.index < self.source.len and isDigit(self.source[self.index])) {
                self.index += 1;
            }
        }

        // Consume any trailing glued identifier characters as invalid (e.g. `123abc`, `0b2`).
        if (self.index < self.source.len and isIdentContinue(self.source[self.index])) {
            valid = false;
            while (self.index < self.source.len and isIdentContinue(self.source[self.index])) {
                self.index += 1;
            }
        }

        _ = start;
        return if (valid) .int_lit else .invalid;
    }

    fn scanString(self: *Lexer) Token.Tag {
        const start = self.index;
        self.index += 1; // opening '"'
        while (self.index < self.source.len) {
            const c = self.source[self.index];
            if (c == '"') {
                self.index += 1;
                const content = self.source[start + 1 .. self.index - 1];
                return if (std.unicode.utf8ValidateSlice(content)) .str_lit else .invalid;
            }
            if (c == '\n') {
                return .invalid;
            }
            if (c == '\\') {
                self.index += 1;
                if (self.index >= self.source.len) return .invalid;
                const esc = self.source[self.index];
                switch (esc) {
                    '"', '\\', 'n', 'r', 't', '0' => self.index += 1,
                    else => return .invalid,
                }
            } else {
                self.index += 1;
            }
        }
        return .invalid;
    }

    fn isIdentStart(c: u8) bool {
        return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
    }

    fn isIdentContinue(c: u8) bool {
        return isIdentStart(c) or isDigit(c);
    }

    fn isDigit(c: u8) bool {
        return c >= '0' and c <= '9';
    }

    fn isHexDigit(c: u8) bool {
        return isDigit(c) or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
    }
};

test "lexer basic tokens and newline tracking" {
    const src =
        \\// comment
        \\export function add(a: i32, b: i32): i32 {
        \\    for (i in 0..8) {
        \\        return 0xff + 0b1010
        \\    }
        \\}
    ;
    var lex = Lexer.init(src);
    const expected = [_]struct { tag: Token.Tag, nl: bool }{
        .{ .tag = .kw_export, .nl = true },
        .{ .tag = .kw_function, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .l_paren, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .colon, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .comma, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .colon, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .r_paren, .nl = false },
        .{ .tag = .colon, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .l_brace, .nl = false },
        .{ .tag = .kw_for, .nl = true },
        .{ .tag = .l_paren, .nl = false },
        .{ .tag = .ident, .nl = false },
        .{ .tag = .kw_in, .nl = false },
        .{ .tag = .int_lit, .nl = false },
        .{ .tag = .dot_dot, .nl = false },
        .{ .tag = .int_lit, .nl = false },
        .{ .tag = .r_paren, .nl = false },
        .{ .tag = .l_brace, .nl = false },
        .{ .tag = .kw_return, .nl = true },
        .{ .tag = .int_lit, .nl = false },
        .{ .tag = .plus, .nl = false },
        .{ .tag = .int_lit, .nl = false },
        .{ .tag = .r_brace, .nl = true },
        .{ .tag = .r_brace, .nl = true },
        .{ .tag = .eof, .nl = false },
    };

    for (expected) |exp| {
        const tok = lex.next();
        try std.testing.expectEqual(exp.tag, tok.tag);
        try std.testing.expectEqual(exp.nl, tok.newline_before);
    }
}

test "lexer invalid literals" {
    const cases = [_][]const u8{
        "0x",
        "0b",
        "0b102",
        "123abc",
        "\"unterminated",
        "\"bad\\qescape\"",
        "\"\xff\"",
    };
    for (cases) |case| {
        var lex = Lexer.init(case);
        const tok = lex.next();
        try std.testing.expectEqual(Token.Tag.invalid, tok.tag);
    }
}
