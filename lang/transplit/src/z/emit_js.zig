const std = @import("std");
const ast = @import("ast.zig");

pub const EmitOptions = struct {
    jsx_factory: []const u8 = "__h",
    emit_exports: bool = false,
};

pub const Emitter = struct {
    allocator: std.mem.Allocator,
    opts: EmitOptions,
    buf: std.ArrayList(u8) = .empty,
    indent_level: u32 = 0,
    tmp_counter: u32 = 0,
    unions: std.StringHashMap(void),

    pub fn init(allocator: std.mem.Allocator, opts: EmitOptions) Emitter {
        return .{
            .allocator = allocator,
            .opts = opts,
            .unions = std.StringHashMap(void).init(allocator),
        };
    }

    pub fn emit(self: *Emitter, prog: ast.Program) ![]u8 {
        // Pre-pass: collect declared union names so `Task.done { ... }` injects `kind: "done"`.
        for (prog.items) |stmt| {
            if (stmt.kind == .union_decl) {
                try self.unions.put(stmt.kind.union_decl.name, {});
            }
        }
        for (prog.items) |stmt| {
            try self.emitStmt(stmt);
        }
        return self.buf.items;
    }

    fn write(self: *Emitter, text: []const u8) !void {
        try self.buf.appendSlice(self.allocator, text);
    }

    fn writeByte(self: *Emitter, b: u8) !void {
        try self.buf.append(self.allocator, b);
    }

    fn writeIndent(self: *Emitter) !void {
        var i: u32 = 0;
        while (i < self.indent_level) : (i += 1) {
            try self.write("  ");
        }
    }

    fn nextTmp(self: *Emitter, prefix: []const u8) ![]const u8 {
        self.tmp_counter += 1;
        return std.fmt.allocPrint(self.allocator, "{s}{d}", .{ prefix, self.tmp_counter });
    }

    fn emitStmt(self: *Emitter, stmt: ast.Stmt) anyerror!void {
        switch (stmt.kind) {
            .type_decl => {}, // Erased at JS runtime
            .import_decl => |imp| {
                try self.writeIndent();
                switch (imp.kind) {
                    .named => |specs| {
                        try self.write("import { ");
                        for (specs, 0..) |s, i| {
                            if (i > 0) try self.write(", ");
                            try self.write(s.name);
                            if (s.alias) |a| {
                                try self.write(" as ");
                                try self.write(a);
                            }
                        }
                        try self.write(" } from ");
                        try self.write(imp.source);
                        try self.write(";\n");
                    },
                    .default => |name| {
                        try self.write("import ");
                        try self.write(name);
                        try self.write(" from ");
                        try self.write(imp.source);
                        try self.write(";\n");
                    },
                    .side_effect => {
                        try self.write("import ");
                        try self.write(imp.source);
                        try self.write(";\n");
                    },
                }
            },
            .enum_decl => |ed| {
                try self.writeIndent();
                if (ed.is_pub and self.opts.emit_exports) try self.write("export ");
                try self.write("const ");
                try self.write(ed.name);
                try self.write(" = { ");
                for (ed.variants, 0..) |v, i| {
                    if (i > 0) try self.write(", ");
                    try self.write(v.name);
                    try self.write(": ");
                    if (v.value) |val| {
                        try self.write(val);
                    } else {
                        try self.writeByte('"');
                        try self.write(v.name);
                        try self.writeByte('"');
                    }
                }
                try self.write(" };\n");
            },
            .union_decl => |ud| {
                try self.writeIndent();
                if (ud.is_pub and self.opts.emit_exports) try self.write("export ");
                try self.write("const ");
                try self.write(ud.name);
                try self.write(" = { ");
                for (ud.variants, 0..) |v, i| {
                    if (i > 0) try self.write(", ");
                    try self.write(v.name);
                    switch (v.payload) {
                        .none => {
                            try self.write(": { kind: \"");
                            try self.write(v.name);
                            try self.write("\" }");
                        },
                        .single_type => {
                            try self.write(": (v) => ({ kind: \"");
                            try self.write(v.name);
                            try self.write("\", value: v })");
                        },
                        .record => {
                            try self.write(": (v) => Object.assign({ kind: \"");
                            try self.write(v.name);
                            try self.write("\" }, v)");
                        },
                    }
                }
                try self.write(" };\n");
            },
            .error_decl => |er| {
                try self.writeIndent();
                if (er.is_pub and self.opts.emit_exports) try self.write("export ");
                try self.write("const ");
                try self.write(er.name);
                try self.write(" = { ");
                for (er.variants, 0..) |v, i| {
                    if (i > 0) try self.write(", ");
                    try self.write(v);
                    try self.write(": { __zerr: \"");
                    try self.write(v);
                    try self.write("\" }");
                }
                try self.write(" };\n");
            },
            .fn_decl => |fd| {
                try self.writeIndent();
                if (fd.is_pub and self.opts.emit_exports) try self.write("export ");
                if (fd.is_async) try self.write("async ");
                try self.write("function ");
                try self.write(fd.name);
                try self.emitParams(fd.params);
                try self.write(" ");
                try self.emitBlock(fd.body);
                try self.writeByte('\n');
            },
            .var_decl => |vd| {
                // Fast-path `const x = try expr` (zero closure, async-safe!)
                if (vd.init.kind == .try_expr) {
                    const tmp = try self.nextTmp("__zt");
                    try self.writeIndent();
                    try self.write("const ");
                    try self.write(tmp);
                    try self.write(" = ");
                    try self.emitExpr(vd.init.kind.try_expr);
                    try self.write(";\n");
                    try self.writeIndent();
                    try self.write("if (");
                    try self.write(tmp);
                    try self.write(" && ");
                    try self.write(tmp);
                    try self.write(".__zerr) return ");
                    try self.write(tmp);
                    try self.write(";\n");
                    try self.writeIndent();
                    if (vd.is_pub and self.opts.emit_exports) try self.write("export ");
                    try self.write(if (vd.is_const) "const " else "let ");
                    try self.emitBindingPattern(vd.pattern);
                    try self.write(" = ");
                    try self.write(tmp);
                    try self.write(";\n");
                    return;
                }
                try self.writeIndent();
                if (vd.is_pub and self.opts.emit_exports) try self.write("export ");
                try self.write(if (vd.is_const) "const " else "let ");
                try self.emitBindingPattern(vd.pattern);
                try self.write(" = ");
                try self.emitExpr(vd.init);
                try self.write(";\n");
            },
            .if_stmt => |is| {
                try self.writeIndent();
                try self.write("if (");
                try self.emitExpr(is.cond);
                try self.write(") ");
                try self.emitBlock(is.then_body);
                if (is.else_body) |eb| {
                    try self.write(" else ");
                    if (eb.len == 1 and eb[0].kind == .if_stmt) {
                        // Emit `else if (...)` cleanly without extra indent
                        const saved = self.indent_level;
                        self.indent_level = 0;
                        try self.emitStmt(eb[0]);
                        self.indent_level = saved;
                        return;
                    }
                    try self.emitBlock(eb);
                }
                try self.writeByte('\n');
            },
            .for_range => |fr| {
                const end_tmp = try self.nextTmp("__ze");
                try self.writeIndent();
                try self.write("for (let ");
                try self.write(fr.iter_name);
                try self.write(" = ");
                try self.emitExpr(fr.start);
                try self.write(", ");
                try self.write(end_tmp);
                try self.write(" = ");
                try self.emitExpr(fr.end);
                try self.write("; ");
                try self.write(fr.iter_name);
                try self.write(" < ");
                try self.write(end_tmp);
                try self.write("; ");
                try self.write(fr.iter_name);
                try self.write(" += 1) ");
                try self.emitBlock(fr.body);
                try self.writeByte('\n');
            },
            .for_iter => |fi| {
                try self.writeIndent();
                if (fi.index_name) |idx| {
                    const arr_tmp = try self.nextTmp("__za");
                    try self.write("for (let ");
                    try self.write(idx);
                    try self.write(" = 0, ");
                    try self.write(arr_tmp);
                    try self.write(" = ");
                    try self.emitExpr(fi.iterable);
                    try self.write("; ");
                    try self.write(idx);
                    try self.write(" < ");
                    try self.write(arr_tmp);
                    try self.write(".length; ");
                    try self.write(idx);
                    try self.write(" += 1) {\n");
                    self.indent_level += 1;
                    try self.writeIndent();
                    try self.write("const ");
                    try self.write(fi.item_name);
                    try self.write(" = ");
                    try self.write(arr_tmp);
                    try self.writeByte('[');
                    try self.write(idx);
                    try self.write("];\n");
                    for (fi.body) |s| try self.emitStmt(s);
                    self.indent_level -= 1;
                    try self.writeIndent();
                    try self.write("}\n");
                } else {
                    try self.write("for (const ");
                    try self.write(fi.item_name);
                    try self.write(" of ");
                    try self.emitExpr(fi.iterable);
                    try self.write(") ");
                    try self.emitBlock(fi.body);
                    try self.writeByte('\n');
                }
            },
            .while_stmt => |ws| {
                try self.writeIndent();
                try self.write("while (");
                try self.emitExpr(ws.cond);
                try self.write(") ");
                try self.emitBlock(ws.body);
                try self.writeByte('\n');
            },
            .throw_stmt => |e| {
                try self.writeIndent();
                try self.write("throw ");
                try self.emitExpr(e);
                try self.write(";\n");
            },
            .try_catch_stmt => |tc| {
                try self.writeIndent();
                try self.write("try ");
                try self.emitBlock(tc.body);
                if (tc.handler) |h| {
                    try self.write(" catch ");
                    if (tc.err_binding) |eb| {
                        try self.writeByte('(');
                        try self.write(eb);
                        try self.write(") ");
                    } else {
                        try self.write("(__e) ");
                    }
                    try self.emitBlock(h);
                }
                if (tc.finalizer) |fin| {
                    try self.write(" finally ");
                    try self.emitBlock(fin);
                }
                try self.writeByte('\n');
            },
            .return_stmt => |maybe_expr| {
                if (maybe_expr) |e| {
                    if (e.kind == .try_expr) {
                        const tmp = try self.nextTmp("__zt");
                        try self.writeIndent();
                        try self.write("const ");
                        try self.write(tmp);
                        try self.write(" = ");
                        try self.emitExpr(e.kind.try_expr);
                        try self.write(";\n");
                        try self.writeIndent();
                        try self.write("return ");
                        try self.write(tmp);
                        try self.write(";\n");
                        return;
                    }
                    try self.writeIndent();
                    try self.write("return ");
                    try self.emitExpr(e);
                    try self.write(";\n");
                } else {
                    try self.writeIndent();
                    try self.write("return;\n");
                }
            },
            .break_stmt => {
                try self.writeIndent();
                try self.write("break;\n");
            },
            .continue_stmt => {
                try self.writeIndent();
                try self.write("continue;\n");
            },
            .assign_stmt => |as| {
                try self.writeIndent();
                try self.emitExpr(as.lhs);
                try self.write(" ");
                try self.write(assignOpStr(as.op));
                try self.write(" ");
                try self.emitExpr(as.rhs);
                try self.write(";\n");
            },
            .expr_stmt => |e| {
                if (e.kind == .try_expr) {
                    const tmp = try self.nextTmp("__zt");
                    try self.writeIndent();
                    try self.write("const ");
                    try self.write(tmp);
                    try self.write(" = ");
                    try self.emitExpr(e.kind.try_expr);
                    try self.write(";\n");
                    try self.writeIndent();
                    try self.write("if (");
                    try self.write(tmp);
                    try self.write(" && ");
                    try self.write(tmp);
                    try self.write(".__zerr) return ");
                    try self.write(tmp);
                    try self.write(";\n");
                    return;
                }
                if (e.kind == .match_expr) {
                    try self.emitMatchStmt(e.kind.match_expr.subject, e.kind.match_expr.arms);
                    return;
                }
                try self.writeIndent();
                try self.emitExpr(e);
                try self.write(";\n");
            },
        }
    }

    fn emitBlock(self: *Emitter, stmts: []const ast.Stmt) anyerror!void {
        try self.write("{\n");
        self.indent_level += 1;
        for (stmts) |s| try self.emitStmt(s);
        self.indent_level -= 1;
        try self.writeIndent();
        try self.writeByte('}');
    }

    fn emitParams(self: *Emitter, params: []const ast.Param) !void {
        try self.writeByte('(');
        for (params, 0..) |p, i| {
            if (i > 0) try self.write(", ");
            try self.write(p.name);
            if (p.default) |def| {
                try self.write(" = ");
                try self.emitExpr(def);
            }
        }
        try self.writeByte(')');
    }

    fn emitBindingPattern(self: *Emitter, pat: ast.BindingPattern) !void {
        switch (pat) {
            .ident => |name| try self.write(name),
            .object => |fields| {
                try self.write("{ ");
                for (fields, 0..) |f, i| {
                    if (i > 0) try self.write(", ");
                    try self.write(f.key);
                    if (f.alias) |a| {
                        try self.write(": ");
                        try self.write(a);
                    }
                }
                try self.write(" }");
            },
            .array => |names| {
                try self.write("[");
                for (names, 0..) |n, i| {
                    if (i > 0) try self.write(", ");
                    try self.write(n);
                }
                try self.write("]");
            },
        }
    }

    fn emitMatchStmt(self: *Emitter, subject: *const ast.Expr, arms: []const ast.MatchArm) !void {
        const ms = try self.nextTmp("__ms");
        try self.writeIndent();
        try self.write("{\n");
        self.indent_level += 1;
        try self.writeIndent();
        try self.write("const ");
        try self.write(ms);
        try self.write(" = ");
        try self.emitExpr(subject);
        try self.write(";\n");
        try self.emitMatchChain(ms, arms, false);
        self.indent_level -= 1;
        try self.writeIndent();
        try self.write("}\n");
    }

    fn emitMatchChain(self: *Emitter, ms: []const u8, arms: []const ast.MatchArm, is_expr: bool) anyerror!void {
        for (arms, 0..) |arm, i| {
            try self.writeIndent();
            if (i > 0) try self.write("else ");
            switch (arm.pattern) {
                .wildcard_else => {},
                .null_lit => {
                    try self.write("if (");
                    try self.write(ms);
                    try self.write(" === null || ");
                    try self.write(ms);
                    try self.write(" === undefined) ");
                },
                .bool_lit => |b| {
                    try self.write("if (");
                    try self.write(ms);
                    try self.write(" === ");
                    try self.write(if (b) "true" else "false");
                    try self.write(") ");
                },
                .int_lit => |n| {
                    try self.write("if (");
                    try self.write(ms);
                    try self.write(" === ");
                    try self.emitNumberLiteral(n);
                    try self.write(") ");
                },
                .string_lit => |s| {
                    try self.write("if (");
                    try self.write(ms);
                    try self.write(" === ");
                    try self.write(s);
                    try self.write(") ");
                },
                .variant => |v| {
                    try self.write("if (");
                    try self.write(ms);
                    try self.write(" === \"");
                    try self.write(v.name);
                    try self.write("\" || (");
                    try self.write(ms);
                    try self.write(" && ");
                    try self.write(ms);
                    try self.write(".kind === \"");
                    try self.write(v.name);
                    try self.write("\")) ");
                },
                .opt_binding => {
                    try self.write("if (");
                    try self.write(ms);
                    try self.write(" !== null && ");
                    try self.write(ms);
                    try self.write(" !== undefined) ");
                },
                .ident => {},
            }

            try self.write("{\n");
            self.indent_level += 1;
            switch (arm.pattern) {
                .variant => |v| if (v.binding) |b| {
                    try self.writeIndent();
                    try self.write("const ");
                    try self.write(b);
                    try self.write(" = ");
                    try self.write(ms);
                    try self.write(";\n");
                },
                .opt_binding => |b| {
                    try self.writeIndent();
                    try self.write("const ");
                    try self.write(b);
                    try self.write(" = ");
                    try self.write(ms);
                    try self.write(";\n");
                },
                .ident => |b| {
                    try self.writeIndent();
                    try self.write("const ");
                    try self.write(b);
                    try self.write(" = ");
                    try self.write(ms);
                    try self.write(";\n");
                },
                else => {},
            }
            switch (arm.body) {
                .block => |stmts| {
                    for (stmts) |s| try self.emitStmt(s);
                },
                .expr => |e| {
                    try self.writeIndent();
                    if (is_expr) try self.write("return ");
                    try self.emitExpr(e);
                    try self.write(";\n");
                },
            }
            self.indent_level -= 1;
            try self.writeIndent();
            try self.write("}\n");
        }
    }

    fn emitExpr(self: *Emitter, expr: *const ast.Expr) anyerror!void {
        switch (expr.kind) {
            .int_lit => |n| try self.emitNumberLiteral(n),
            .float_lit => |f| try self.emitNumberLiteral(f),
            .bool_lit => |b| try self.write(if (b) "true" else "false"),
            .string_lit => |s| try self.write(s),
            .null_lit => try self.write("null"),
            .undef_lit => try self.write("undefined"),
            .ident => |name| try self.write(name),
            .error_val => |name| {
                try self.write("({ __zerr: \"");
                try self.write(name);
                try self.write("\" })");
            },
            .enum_lit => |name| {
                try self.writeByte('"');
                try self.write(name);
                try self.writeByte('"');
            },
            .template_lit => |parts| {
                try self.writeByte('`');
                for (parts) |p| {
                    switch (p) {
                        .text => |t| try self.write(t),
                        .expr => |e| {
                            try self.write("${");
                            try self.emitExpr(e);
                            try self.writeByte('}');
                        },
                    }
                }
                try self.writeByte('`');
            },
            .array_lit => |elems| {
                try self.writeByte('[');
                for (elems, 0..) |el, i| {
                    if (i > 0) try self.write(", ");
                    switch (el) {
                        .expr => |e| try self.emitExpr(e),
                        .spread => |e| {
                            try self.write("...");
                            try self.emitExpr(e);
                        },
                    }
                }
                try self.writeByte(']');
            },
            .object_lit => |fields| {
                try self.write("({");
                for (fields, 0..) |f, i| {
                    if (i > 0) try self.write(", ");
                    switch (f) {
                        .pair => |p| {
                            try self.write(p.key);
                            try self.write(": ");
                            try self.emitExpr(p.value);
                        },
                        .shorthand => |name| try self.write(name),
                        .spread => |e| {
                            try self.write("...");
                            try self.emitExpr(e);
                        },
                    }
                }
                try self.write("})");
            },
            .struct_lit => |sl| {
                // If `UnionName.variant { ... }`, inject `kind: "variant"`
                var variant_tag: ?[]const u8 = null;
                if (sl.type_expr.kind == .field_access) {
                    const fa = sl.type_expr.kind.field_access;
                    if (fa.obj.kind == .ident and self.unions.contains(fa.obj.kind.ident)) {
                        variant_tag = fa.field;
                    }
                }
                try self.write("({");
                var first = true;
                if (variant_tag) |vt| {
                    try self.write(" kind: \"");
                    try self.write(vt);
                    try self.writeByte('"');
                    first = false;
                }
                for (sl.fields) |f| {
                    if (!first) try self.write(", ");
                    first = false;
                    try self.write(f.name);
                    try self.write(": ");
                    try self.emitExpr(f.value);
                }
                try self.write(" })");
            },
            .unary => |u| {
                try self.write(switch (u.op) {
                    .not => "!",
                    .bit_not => "~",
                    .neg => "-",
                    .typeof_op => "typeof ",
                    .delete_op => "delete ",
                });
                try self.writeByte('(');
                try self.emitExpr(u.operand);
                try self.writeByte(')');
            },
            .binary => |b| {
                try self.writeByte('(');
                try self.emitExpr(b.lhs);
                try self.write(" ");
                try self.write(binaryOpStr(b.op));
                try self.write(" ");
                try self.emitExpr(b.rhs);
                try self.writeByte(')');
            },
            .orelse_expr => |o| {
                const tmp = try self.nextTmp("__zo");
                try self.write("((");
                try self.write(tmp);
                try self.write(") => (");
                try self.write(tmp);
                try self.write(" !== null && ");
                try self.write(tmp);
                try self.write(" !== undefined ? ");
                try self.write(tmp);
                try self.write(" : (");
                try self.emitExpr(o.rhs);
                try self.write(")))(");
                try self.emitExpr(o.lhs);
                try self.writeByte(')');
            },
            .try_expr => |inner| {
                // Fallback for `try` nested inside larger expressions
                try self.emitExpr(inner);
            },
            .await_expr => |inner| {
                try self.write("(await ");
                try self.emitExpr(inner);
                try self.writeByte(')');
            },
            .catch_expr => |c| {
                const tmp = try self.nextTmp("__zc");
                try self.write("((");
                try self.write(tmp);
                try self.write(") => { if (");
                try self.write(tmp);
                try self.write(" && ");
                try self.write(tmp);
                try self.write(".__zerr) { ");
                if (c.err_binding) |eb| {
                    try self.write("const ");
                    try self.write(eb);
                    try self.write(" = ");
                    try self.write(tmp);
                    try self.write(".__zerr; ");
                }
                switch (c.rhs) {
                    .expr => |e| {
                        try self.write("return ");
                        try self.emitExpr(e);
                        try self.write("; ");
                    },
                    .block => |stmts| {
                        try self.writeByte('\n');
                        self.indent_level += 1;
                        for (stmts) |s| try self.emitStmt(s);
                        self.indent_level -= 1;
                    },
                }
                try self.write("} return ");
                try self.write(tmp);
                try self.write("; })(");
                try self.emitExpr(c.lhs);
                try self.writeByte(')');
            },
            .if_expr => |ie| {
                try self.writeByte('(');
                try self.emitExpr(ie.cond);
                try self.write(" ? ");
                try self.emitExpr(ie.then_expr);
                try self.write(" : ");
                try self.emitExpr(ie.else_expr);
                try self.writeByte(')');
            },
            .match_expr => |me| {
                const ms = try self.nextTmp("__ms");
                try self.write("((");
                try self.write(ms);
                try self.write(") => {\n");
                self.indent_level += 1;
                try self.emitMatchChain(ms, me.arms, true);
                self.indent_level -= 1;
                try self.writeIndent();
                try self.write("})(");
                try self.emitExpr(me.subject);
                try self.writeByte(')');
            },
            .fn_expr => |fe| {
                try self.writeByte('(');
                if (fe.is_async) try self.write("async ");
                switch (fe.body) {
                    .expr => |e| {
                        try self.emitParams(fe.params);
                        try self.write(" => ");
                        try self.emitExpr(e);
                    },
                    .block => |stmts| {
                        try self.write("function");
                        try self.emitParams(fe.params);
                        try self.write(" ");
                        try self.emitBlock(stmts);
                    },
                }
                try self.writeByte(')');
            },
            .field_access => |fa| {
                try self.emitExpr(fa.obj);
                try self.writeByte('.');
                try self.write(fa.field);
            },
            .opt_field_access => |fa| {
                try self.emitExpr(fa.obj);
                try self.write("?.");
                try self.write(fa.field);
            },
            .index_access => |ia| {
                try self.emitExpr(ia.obj);
                try self.writeByte('[');
                try self.emitExpr(ia.index);
                try self.writeByte(']');
            },
            .call => |c| {
                // Handle primitive casts like `u64(x)`, `i32(x)`, `bool(x)`, `string(x)`
                if (c.callee.kind == .ident and c.args.len == 1 and c.args[0] == .expr) {
                    const cname = c.callee.kind.ident;
                    if (isNumericTypeName(cname)) {
                        try self.write("Number(");
                        try self.emitExpr(c.args[0].expr);
                        try self.writeByte(')');
                        return;
                    }
                    if (std.mem.eql(u8, cname, "bool")) {
                        try self.write("Boolean(");
                        try self.emitExpr(c.args[0].expr);
                        try self.writeByte(')');
                        return;
                    }
                    if (std.mem.eql(u8, cname, "string")) {
                        try self.write("String(");
                        try self.emitExpr(c.args[0].expr);
                        try self.writeByte(')');
                        return;
                    }
                }
                try self.emitExpr(c.callee);
                try self.writeByte('(');
                for (c.args, 0..) |a, i| {
                    if (i > 0) try self.write(", ");
                    switch (a) {
                        .expr => |e| try self.emitExpr(e),
                        .spread => |e| {
                            try self.write("...");
                            try self.emitExpr(e);
                        },
                    }
                }
                try self.writeByte(')');
            },
            .new_expr => |ne| {
                try self.write("new ");
                try self.emitExpr(ne.callee);
                try self.writeByte('(');
                for (ne.args, 0..) |a, i| {
                    if (i > 0) try self.write(", ");
                    switch (a) {
                        .expr => |e| try self.emitExpr(e),
                        .spread => |e| {
                            try self.write("...");
                            try self.emitExpr(e);
                        },
                    }
                }
                try self.writeByte(')');
            },
            .jsx => |el| try self.emitJsx(el),
        }
    }

    fn emitJsx(self: *Emitter, el: ast.JsxElement) anyerror!void {
        const is_vnode_h = std.mem.eql(u8, self.opts.jsx_factory, "__h");
        try self.write(self.opts.jsx_factory);
        try self.writeByte('(');
        if (el.tag) |tag| {
            // Lowercase tag = intrinsic DOM element ("div", "button"); uppercase / member = component identifier
            if (tag.len > 0 and tag[0] >= 'a' and tag[0] <= 'z' and std.mem.indexOfScalar(u8, tag, '.') == null) {
                try self.writeByte('"');
                try self.write(tag);
                try self.writeByte('"');
            } else {
                try self.write(tag);
            }
        } else if (!is_vnode_h and std.mem.startsWith(u8, self.opts.jsx_factory, "React.")) {
            try self.write("React.Fragment");
        } else {
            try self.write("null");
        }

        try self.write(", ");
        if (el.attrs.len == 0) {
            try self.write("null");
        } else {
            var has_spread = false;
            for (el.attrs) |a| {
                if (a == .spread) {
                    has_spread = true;
                    break;
                }
            }
            if (has_spread) {
                try self.write("Object.assign({}");
                for (el.attrs) |a| {
                    try self.write(", ");
                    switch (a) {
                        .spread => |e| try self.emitExpr(e),
                        .named => |n| {
                            try self.write("{ ");
                            try self.emitJsxAttrKey(n.name);
                            try self.write(": ");
                            try self.emitJsxAttrValue(n.value);
                            try self.write(" }");
                        },
                    }
                }
                try self.writeByte(')');
            } else {
                try self.write("{ ");
                for (el.attrs, 0..) |a, i| {
                    if (i > 0) try self.write(", ");
                    const n = a.named;
                    try self.emitJsxAttrKey(n.name);
                    try self.write(": ");
                    try self.emitJsxAttrValue(n.value);
                }
                try self.write(" }");
            }
        }

        if (is_vnode_h) {
            try self.write(", [");
            for (el.children, 0..) |ch, i| {
                if (i > 0) try self.write(", ");
                switch (ch) {
                    .text => |t| try self.emitJsString(t),
                    .expr => |e| try self.emitExpr(e),
                    .elem => |sub| try self.emitJsx(sub),
                }
            }
            try self.write("])");
        } else {
            for (el.children) |ch| {
                try self.write(", ");
                switch (ch) {
                    .text => |t| try self.emitJsString(t),
                    .expr => |e| try self.emitExpr(e),
                    .elem => |sub| try self.emitJsx(sub),
                }
            }
            try self.writeByte(')');
        }
    }

    fn emitJsxAttrKey(self: *Emitter, name: []const u8) !void {
        if (std.mem.indexOfScalar(u8, name, '-') != null) {
            try self.writeByte('"');
            try self.write(name);
            try self.writeByte('"');
        } else {
            try self.write(name);
        }
    }

    fn emitJsxAttrValue(self: *Emitter, val: ast.JsxAttrValue) anyerror!void {
        switch (val) {
            .bool_true => try self.write("true"),
            .string => |s| try self.write(s),
            .expr => |e| try self.emitExpr(e),
        }
    }

    fn emitJsString(self: *Emitter, raw: []const u8) !void {
        try self.writeByte('"');
        for (raw) |c| {
            switch (c) {
                '"' => try self.write("\\\""),
                '\\' => try self.write("\\\\"),
                '\n' => try self.write("\\n"),
                '\r' => try self.write("\\r"),
                '\t' => try self.write("\\t"),
                else => try self.writeByte(c),
            }
        }
        try self.writeByte('"');
    }

    fn emitNumberLiteral(self: *Emitter, text: []const u8) !void {
        for (text) |c| {
            if (c != '_') try self.writeByte(c);
        }
    }
};

fn isNumericTypeName(name: []const u8) bool {
    const map = std.StaticStringMap(void).initComptime(.{
        .{ "u8", {} },   .{ "u16", {} },  .{ "u32", {} },  .{ "u64", {} },  .{ "u128", {} },
        .{ "i8", {} },   .{ "i16", {} },  .{ "i32", {} },  .{ "i64", {} },  .{ "i128", {} },
        .{ "f32", {} },  .{ "f64", {} },
    });
    return map.has(name);
}

fn assignOpStr(op: ast.AssignOp) []const u8 {
    return switch (op) {
        .assign => "=",
        .add_assign => "+=",
        .sub_assign => "-=",
        .mul_assign => "*=",
        .div_assign => "/=",
        .mod_assign => "%=",
        .and_assign => "&=",
        .or_assign => "|=",
        .xor_assign => "^=",
        .shl_assign => "<<=",
        .shr_assign => ">>=",
    };
}

fn binaryOpStr(op: ast.BinaryOp) []const u8 {
    return switch (op) {
        .or_op => "||",
        .and_op => "&&",
        .eq => "===",
        .ne => "!==",
        .lt => "<",
        .le => "<=",
        .gt => ">",
        .ge => ">=",
        .bit_or => "|",
        .bit_xor => "^",
        .bit_and => "&",
        .shl => "<<",
        .shr => ">>",
        .add => "+",
        .sub => "-",
        .concat => "+",
        .mul => "*",
        .div => "/",
        .mod => "%",
    };
}
