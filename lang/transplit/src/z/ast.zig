const std = @import("std");

pub const Profile = enum {
    sz,
    xz,
    cz,

    pub fn isScript(self: Profile) bool {
        return self == .sz or self == .xz;
    }

    pub fn allowJsx(self: Profile) bool {
        return self == .xz;
    }
};

pub const Span = struct {
    start: u32,
    end: u32,
    line: u32,
    col: u32,
};

pub const Program = struct {
    items: []const Stmt,
};

// --- Types ---

pub const TypeExpr = union(enum) {
    named: []const u8,
    bounded_string: []const u8, // capacity literal text
    optional: *const TypeExpr,
    array: struct { elem: *const TypeExpr, len: []const u8 },
    slice: *const TypeExpr,
    error_union: struct { err: ?*const TypeExpr, ok: *const TypeExpr },
    generic: struct { name: []const u8, args: []const *const TypeExpr },
    fn_type: struct { params: []const *const TypeExpr, ret: ?*const TypeExpr },
};

pub const TypeField = struct {
    name: []const u8,
    ty: *const TypeExpr,
    span: Span,
};

pub const EnumVariant = struct {
    name: []const u8,
    value: ?[]const u8 = null,
};

pub const UnionVariantPayload = union(enum) {
    none,
    single_type: *const TypeExpr,
    record: []const TypeField,
};

pub const UnionVariant = struct {
    name: []const u8,
    payload: UnionVariantPayload,
};

// --- Patterns ---

pub const BindingPattern = union(enum) {
    ident: []const u8,
    object: []const ObjectPatternField,
    array: []const []const u8,
};

pub const ObjectPatternField = struct {
    key: []const u8,
    alias: ?[]const u8 = null,
};

pub const MatchPattern = union(enum) {
    wildcard_else,
    null_lit,
    bool_lit: bool,
    int_lit: []const u8,
    string_lit: []const u8,
    variant: struct { name: []const u8, binding: ?[]const u8 },
    opt_binding: []const u8,
    ident: []const u8,
};

pub const MatchArm = struct {
    pattern: MatchPattern,
    body: MatchBody,
};

pub const MatchBody = union(enum) {
    expr: *const Expr,
    block: []const Stmt,
};

// --- Declarations & Statements ---

pub const ImportSpecifier = struct {
    name: []const u8,
    alias: ?[]const u8 = null,
};

pub const ImportKind = union(enum) {
    named: []const ImportSpecifier,
    default: []const u8,
    side_effect,
};

pub const Param = struct {
    name: []const u8,
    ty: ?*const TypeExpr = null,
    default: ?*const Expr = null,
};

pub const AssignOp = enum {
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
    mod_assign,
    and_assign,
    or_assign,
    xor_assign,
    shl_assign,
    shr_assign,
};

pub const Stmt = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        import_decl: struct {
            kind: ImportKind,
            source: []const u8, // raw string literal including quotes
        },
        type_decl: struct {
            is_pub: bool,
            name: []const u8,
            type_params: []const []const u8,
            body: union(enum) {
                record: []const TypeField,
                alias: *const TypeExpr,
            },
        },
        enum_decl: struct {
            is_pub: bool,
            name: []const u8,
            variants: []const EnumVariant,
        },
        union_decl: struct {
            is_pub: bool,
            name: []const u8,
            variants: []const UnionVariant,
        },
        error_decl: struct {
            is_pub: bool,
            name: []const u8,
            variants: []const []const u8,
        },
        fn_decl: struct {
            is_pub: bool,
            is_async: bool,
            name: []const u8,
            params: []const Param,
            ret_ty: ?*const TypeExpr,
            body: []const Stmt,
        },
        var_decl: struct {
            is_pub: bool,
            is_const: bool,
            pattern: BindingPattern,
            ty: ?*const TypeExpr,
            init: *const Expr,
        },
        if_stmt: struct {
            cond: *const Expr,
            then_body: []const Stmt,
            else_body: ?[]const Stmt,
        },
        for_range: struct {
            iter_name: []const u8,
            start: *const Expr,
            end: *const Expr,
            body: []const Stmt,
        },
        for_iter: struct {
            item_name: []const u8,
            index_name: ?[]const u8,
            iterable: *const Expr,
            body: []const Stmt,
        },
        while_stmt: struct {
            cond: *const Expr,
            body: []const Stmt,
        },
        throw_stmt: *const Expr,
        try_catch_stmt: struct {
            body: []const Stmt,
            err_binding: ?[]const u8,
            handler: ?[]const Stmt,
            finalizer: ?[]const Stmt,
        },
        return_stmt: ?*const Expr,
        break_stmt,
        continue_stmt,
        assign_stmt: struct {
            lhs: *const Expr,
            op: AssignOp,
            rhs: *const Expr,
        },
        expr_stmt: *const Expr,
    };
};

// --- Expressions ---

pub const UnaryOp = enum {
    not,
    bit_not,
    neg,
    typeof_op,
    delete_op,
};

pub const BinaryOp = enum {
    or_op,
    and_op,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,
    bit_or,
    bit_xor,
    bit_and,
    shl,
    shr,
    add,
    sub,
    concat,
    mul,
    div,
    mod,
};

pub const ObjectField = union(enum) {
    pair: struct { key: []const u8, is_string_key: bool, value: *const Expr },
    shorthand: []const u8,
    spread: *const Expr,
};

pub const StructFieldInit = struct {
    name: []const u8,
    value: *const Expr,
};

pub const ArrayElem = union(enum) {
    expr: *const Expr,
    spread: *const Expr,
};

pub const TemplatePart = union(enum) {
    text: []const u8,
    expr: *const Expr,
};

pub const JsxAttr = union(enum) {
    named: struct {
        name: []const u8,
        value: JsxAttrValue,
    },
    spread: *const Expr,
};

pub const JsxAttrValue = union(enum) {
    bool_true,
    string: []const u8, // raw string literal with quotes
    expr: *const Expr,
};

pub const JsxChild = union(enum) {
    text: []const u8,
    expr: *const Expr,
    elem: JsxElement,
};

pub const JsxElement = struct {
    tag: ?[]const u8, // null = fragment <>...</>, otherwise "div" or "Counter" or "Modal.Header"
    attrs: []const JsxAttr,
    children: []const JsxChild,
};

pub const Expr = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        int_lit: []const u8,
        float_lit: []const u8,
        bool_lit: bool,
        string_lit: []const u8, // raw literal with quotes
        template_lit: []const TemplatePart,
        null_lit,
        undef_lit,
        ident: []const u8,
        error_val: []const u8,
        enum_lit: []const u8,
        array_lit: []const ArrayElem,
        object_lit: []const ObjectField,
        struct_lit: struct {
            type_expr: *const Expr, // ident or field_access (e.g. Task.done)
            fields: []const StructFieldInit,
        },
        unary: struct { op: UnaryOp, operand: *const Expr },
        binary: struct { op: BinaryOp, lhs: *const Expr, rhs: *const Expr },
        orelse_expr: struct { lhs: *const Expr, rhs: *const Expr },
        try_expr: *const Expr,
        await_expr: *const Expr,
        catch_expr: struct {
            lhs: *const Expr,
            err_binding: ?[]const u8,
            rhs: MatchBody,
        },
        if_expr: struct {
            cond: *const Expr,
            then_expr: *const Expr,
            else_expr: *const Expr,
        },
        match_expr: struct {
            subject: *const Expr,
            arms: []const MatchArm,
        },
        fn_expr: struct {
            is_async: bool,
            params: []const Param,
            ret_ty: ?*const TypeExpr,
            body: MatchBody,
        },
        field_access: struct { obj: *const Expr, field: []const u8 },
        opt_field_access: struct { obj: *const Expr, field: []const u8 },
        index_access: struct { obj: *const Expr, index: *const Expr },
        call: struct { callee: *const Expr, args: []const ArrayElem },
        new_expr: struct { callee: *const Expr, args: []const ArrayElem },
        jsx: JsxElement,
    };
};
