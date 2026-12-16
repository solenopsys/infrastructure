const std = @import("std");
const lexer = @import("lexer.zig");

pub const Token = lexer.Token;
pub const TokenIndex = lexer.TokenIndex;

pub const NodeIndex = enum(u32) {
    none = 0,
    _,

    pub fn isNone(self: NodeIndex) bool {
        return self == .none;
    }

    pub fn idx(self: NodeIndex) usize {
        return @intFromEnum(self);
    }
};

pub const ExtraIndex = u32;

pub const ExtraRange = struct {
    start: ExtraIndex,
    len: u32,
};

pub const Location = struct {
    line: u32,
    column: u32,
    byte_offset: u32,
};

pub const Diagnostic = struct {
    tag: Tag,
    token: TokenIndex,

    pub const Tag = enum {
        invalid_token,
        expected_top_level_decl,
        expected_ident,
        expected_string,
        expected_token,
        expected_type,
        expected_expr,
        expected_stmt_newline,
        expected_initializer,
        expected_param_type,
        expected_assign_rhs,
        chained_comparison_forbidden,
        max_nesting_depth_exceeded,
    };

    pub fn message(self: Diagnostic) []const u8 {
        return switch (self.tag) {
            .invalid_token => "invalid token",
            .expected_top_level_decl => "expected top-level declaration (`import`, `type`, `function`, or `export`)",
            .expected_ident => "expected identifier",
            .expected_string => "expected string literal",
            .expected_token => "unexpected token",
            .expected_type => "expected type expression",
            .expected_expr => "expected expression",
            .expected_stmt_newline => "expected newline between statements",
            .expected_initializer => "variable declaration requires an initializer",
            .expected_param_type => "function parameter requires an explicit type annotation",
            .expected_assign_rhs => "expected right-hand side expression in assignment",
            .chained_comparison_forbidden => "chained comparisons are forbidden in Fujin",
            .max_nesting_depth_exceeded => "maximum syntax nesting depth exceeded",
        };
    }
};

pub const Node = struct {
    tag: Tag,
    main_token: TokenIndex,
    data: Data = .{},

    pub const Data = struct {
        lhs: u32 = 0,
        rhs: u32 = 0,
    };

    pub const Tag = enum(u8) {
        /// Root module node.
        /// data.lhs = extra_data start, data.rhs = decl count (NodeIndex list).
        root,

        // --- Top-level declarations ---

        /// `import { a, b } from "./path.fjc"`
        /// main_token = `import`
        /// data.lhs = ExtraIndex(ImportDecl), data.rhs = path TokenIndex
        import_decl,

        /// `[export] type Name = TypeExpr`
        /// main_token = `type`
        /// data.lhs = ExtraIndex(TypeDecl), data.rhs = value type NodeIndex
        type_decl,

        /// `[export] function name(params)[: ret] { body }`
        /// main_token = `function`
        /// data.lhs = ExtraIndex(FnDecl), data.rhs = body block NodeIndex
        fn_decl,

        /// `name: Type`
        /// main_token = name TokenIndex
        /// data.lhs = type NodeIndex
        param,

        // --- Type expressions ---

        /// `u64`, `i32`, `bool`, `Address`, `Point`
        /// main_token = ident TokenIndex
        type_ident,

        /// `null`
        /// main_token = `null` TokenIndex
        type_null,

        /// `"pay"` (string literal tag in record/union types)
        /// main_token = str_lit TokenIndex
        type_str_lit,

        /// `T[N]`
        /// main_token = `[` TokenIndex
        /// data.lhs = elem type NodeIndex, data.rhs = length expr NodeIndex
        type_array,

        /// `string[N]`
        /// main_token = `string` ident TokenIndex
        /// data.lhs = length expr NodeIndex
        type_string,

        /// `{ field1: T1, field2: T2 }`
        /// main_token = `{` TokenIndex
        /// data.lhs = extra_data start, data.rhs = field count (NodeIndex list of `.type_field`)
        type_record,

        /// `name: Type` inside record type
        /// main_token = name TokenIndex
        /// data.lhs = type NodeIndex
        type_field,

        /// `A | B | ...`
        /// main_token = first `|` TokenIndex
        /// data.lhs = extra_data start, data.rhs = variant count (NodeIndex list)
        type_union,

        // --- Statements ---

        /// `{ stmt* }`
        /// main_token = `{` TokenIndex
        /// data.lhs = extra_data start, data.rhs = stmt count (NodeIndex list)
        block,

        /// `const name[: Type] = init` / `let name[: Type] = init`
        /// main_token = `const` or `let` TokenIndex
        /// data.lhs = ExtraIndex(VarDecl), data.rhs = init expr NodeIndex
        var_decl,

        /// `if (cond) then_block [else else_node]`
        /// main_token = `if` TokenIndex
        /// data.lhs = cond expr NodeIndex, data.rhs = ExtraIndex(IfStmt)
        if_stmt,

        /// `match (subject) { arm* }`
        /// main_token = `match` TokenIndex
        /// data.lhs = subject expr NodeIndex, data.rhs = ExtraIndex(Range) of `.match_arm`
        match_stmt,

        /// `"tag" => { ... }`
        /// main_token = tag str_lit TokenIndex
        /// data.lhs = body block NodeIndex
        match_arm,

        /// `for (iter in lo..hi) { ... }`
        /// main_token = `for` TokenIndex
        /// data.lhs = ExtraIndex(ForRange), data.rhs = body block NodeIndex
        for_range,

        /// `lhs = rhs`, `lhs += rhs`, `lhs -= rhs`
        /// main_token = operator token (`=`, `+=`, `-=`)
        /// data.lhs = target expr NodeIndex, data.rhs = value expr NodeIndex
        assign,

        /// `return [expr]`
        /// main_token = `return` TokenIndex
        /// data.lhs = optional expr NodeIndex (`.none` for bare `return`)
        return_stmt,

        /// `break`
        /// main_token = `break` TokenIndex
        break_stmt,

        /// `continue`
        /// main_token = `continue` TokenIndex
        continue_stmt,

        /// Expression used as statement (e.g. `emit(sender(), reply)`).
        /// main_token = first token of expr
        /// data.lhs = expr NodeIndex
        expr_stmt,

        // --- Expressions ---

        int_lit,
        bool_lit,
        str_lit,
        null_lit,
        ident,

        /// `base.field`
        /// main_token = `.` TokenIndex
        /// data.lhs = base expr NodeIndex, data.rhs = field ident TokenIndex
        field_access,

        /// `base[index]`
        /// main_token = `[` TokenIndex
        /// data.lhs = base expr NodeIndex, data.rhs = index expr NodeIndex
        index_access,

        /// `callee(arg1, arg2, ...)` (also covers explicit casts `u64(x)`)
        /// main_token = `(` TokenIndex
        /// data.lhs = callee expr NodeIndex, data.rhs = ExtraIndex(Range) of arg NodeIndex
        call,

        /// `!x`, `~x`, `-x`
        /// main_token = unary operator TokenIndex
        /// data.lhs = operand expr NodeIndex
        unary,

        /// `lhs op rhs`
        /// main_token = binary operator TokenIndex
        /// data.lhs = lhs expr NodeIndex, data.rhs = rhs expr NodeIndex
        binary,

        /// `{ field: expr, ... }`
        /// main_token = `{` TokenIndex
        /// data.lhs = extra_data start, data.rhs = field init count (NodeIndex list of `.record_field_init`)
        record_lit,

        /// `field: expr` inside record literal
        /// main_token = field ident TokenIndex
        /// data.lhs = value expr NodeIndex
        record_field_init,

        /// `[expr, ...]`
        /// main_token = `[` TokenIndex
        /// data.lhs = extra_data start, data.rhs = elem count (NodeIndex list)
        array_lit,
    };
};

// --- Structured payloads stored in `Ast.extra_data` ---

pub const ImportDeclExtra = struct {
    items_start: ExtraIndex,
    items_len: u32,
};

pub const TypeDeclExtra = struct {
    name_token: TokenIndex,
    is_export: u32, // 0 or 1
};

pub const FnDeclExtra = struct {
    name_token: TokenIndex,
    is_export: u32, // 0 or 1
    params_start: ExtraIndex,
    params_len: u32,
    ret_type: NodeIndex, // `.none` if omitted
};

pub const VarDeclExtra = struct {
    name_token: TokenIndex,
    type_node: NodeIndex, // `.none` if inferred
};

pub const IfStmtExtra = struct {
    then_block: NodeIndex,
    else_node: NodeIndex, // `.none`, `.block`, or nested `.if_stmt`
};

pub const ForRangeExtra = struct {
    iter_token: TokenIndex,
    lo_expr: NodeIndex,
    hi_expr: NodeIndex,
};

pub const Ast = struct {
    source: []const u8,
    tokens: std.MultiArrayList(Token) = .{},
    nodes: std.MultiArrayList(Node) = .{},
    extra_data: std.ArrayList(u32) = .empty,
    diagnostics: std.ArrayList(Diagnostic) = .empty,

    pub fn deinit(self: *Ast, allocator: std.mem.Allocator) void {
        self.tokens.deinit(allocator);
        self.nodes.deinit(allocator);
        self.extra_data.deinit(allocator);
        self.diagnostics.deinit(allocator);
        self.* = undefined;
    }

    pub fn hasErrors(self: *const Ast) bool {
        return self.diagnostics.items.len > 0;
    }

    pub fn rootNode(self: *const Ast) NodeIndex {
        if (self.nodes.len == 0) return .none;
        return @enumFromInt(0);
    }

    pub fn nodeTag(self: *const Ast, node: NodeIndex) Node.Tag {
        return self.nodes.items(.tag)[node.idx()];
    }

    pub fn nodeMainToken(self: *const Ast, node: NodeIndex) TokenIndex {
        return self.nodes.items(.main_token)[node.idx()];
    }

    pub fn nodeData(self: *const Ast, node: NodeIndex) Node.Data {
        return self.nodes.items(.data)[node.idx()];
    }

    pub fn tokenTag(self: *const Ast, tok: TokenIndex) Token.Tag {
        return self.tokens.items(.tag)[tok.idx()];
    }

    pub fn tokenSlice(self: *const Ast, tok: TokenIndex) []const u8 {
        const start = self.tokens.items(.start)[tok.idx()];
        const len = self.tokens.items(.len)[tok.idx()];
        return self.source[start .. start + len];
    }

    pub fn tokenLocation(self: *const Ast, tok: TokenIndex) Location {
        const offset = self.tokens.items(.start)[tok.idx()];
        var line: u32 = 1;
        var col: u32 = 1;
        for (self.source[0..offset]) |b| {
            if (b == '\n') {
                line += 1;
                col = 1;
            } else {
                col += 1;
            }
        }
        return .{ .line = line, .column = col, .byte_offset = offset };
    }

    pub fn extraData(self: *const Ast, comptime T: type, index: ExtraIndex) T {
        const info = @typeInfo(T).@"struct";
        var result: T = undefined;
        inline for (info.field_names, info.field_types, 0..) |field_name, FieldType, i| {
            const raw = self.extra_data.items[index + i];
            @field(result, field_name) = switch (@typeInfo(FieldType)) {
                .@"enum" => @enumFromInt(raw),
                else => raw,
            };
        }
        return result;
    }

    pub fn extraNodeSlice(self: *const Ast, start: ExtraIndex, len: u32) []const NodeIndex {
        const raw = self.extra_data.items[start .. start + len];
        return @ptrCast(raw);
    }

    pub fn extraTokenSlice(self: *const Ast, start: ExtraIndex, len: u32) []const TokenIndex {
        const raw = self.extra_data.items[start .. start + len];
        return @ptrCast(raw);
    }

    pub fn rootDecls(self: *const Ast) []const NodeIndex {
        if (self.nodes.len == 0) return &.{};
        const data = self.nodeData(self.rootNode());
        return self.extraNodeSlice(data.lhs, data.rhs);
    }
};
