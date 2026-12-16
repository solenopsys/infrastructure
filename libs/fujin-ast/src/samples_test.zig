const std = @import("std");
const build_options = @import("build_options");
const fujin = @import("root.zig");

const samples_dir = build_options.samples_dir;

const SampleSpec = struct {
    filename: []const u8,
    expected_decls: usize,
};

const official_samples = [_]SampleSpec{
    .{ .filename = "01_primitives.fjc", .expected_decls = 3 },
    .{ .filename = "02_simple_type.fjc", .expected_decls = 3 },
    .{ .filename = "03_add.fjc", .expected_decls = 4 },
    .{ .filename = "04_quote.fjc", .expected_decls = 4 },
    .{ .filename = "05_for.fjc", .expected_decls = 4 },
    .{ .filename = "06_union.fjc", .expected_decls = 4 },
    .{ .filename = "07_pair.fjc", .expected_decls = 4 },
    .{ .filename = "08_arrays.fjc", .expected_decls = 4 },
    .{ .filename = "09_fields.fjc", .expected_decls = 4 },
    .{ .filename = "10_import_export.fjc", .expected_decls = 3 },
    .{ .filename = "11_messages.fjc", .expected_decls = 4 },
};

fn parseAndCheckNoErrors(allocator: std.mem.Allocator, source: []const u8) !fujin.Ast {
    var tree = try fujin.parse(allocator, source);
    errdefer tree.deinit(allocator);
    if (tree.hasErrors()) {
        for (tree.diagnostics.items) |diag| {
            const loc = tree.tokenLocation(diag.token);
            std.debug.print("parse error at {d}:{d}: {s} (token='{s}')\n", .{
                loc.line,
                loc.column,
                diag.message(),
                tree.tokenSlice(diag.token),
            });
        }
        return error.UnexpectedParseDiagnostics;
    }
    return tree;
}

test "parse all 11 official fujin samples without errors" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;

    for (official_samples) |spec| {
        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ samples_dir, spec.filename });
        defer gpa.free(path);

        const source = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1024 * 1024));
        defer gpa.free(source);

        var tree = try parseAndCheckNoErrors(gpa, source);
        defer tree.deinit(gpa);

        try std.testing.expectEqual(spec.expected_decls, tree.rootDecls().len);

        // Verify deterministic AST dumper traverses every node cleanly.
        const dumped = try fujin.dumpAlloc(gpa, &tree);
        defer gpa.free(dumped);
        try std.testing.expect(dumped.len > 0);
    }
}

test "04_quote.fjc exact AST structure" {
    const gpa = std.testing.allocator;
    const source = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        samples_dir ++ "/04_quote.fjc",
        gpa,
        .limited(64 * 1024),
    );
    defer gpa.free(source);

    var tree = try parseAndCheckNoErrors(gpa, source);
    defer tree.deinit(gpa);

    const decls = tree.rootDecls();
    try std.testing.expectEqual(@as(usize, 4), decls.len);
    try std.testing.expectEqual(fujin.Node.Tag.type_decl, tree.nodeTag(decls[0]));
    try std.testing.expectEqual(fujin.Node.Tag.type_decl, tree.nodeTag(decls[1]));
    try std.testing.expectEqual(fujin.Node.Tag.fn_decl, tree.nodeTag(decls[2]));
    try std.testing.expectEqual(fujin.Node.Tag.fn_decl, tree.nodeTag(decls[3]));

    const fee_extra = tree.extraData(fujin.ast.FnDeclExtra, tree.nodeData(decls[2]).lhs);
    try std.testing.expectEqualStrings("feeFor", tree.tokenSlice(fee_extra.name_token));
    try std.testing.expectEqual(@as(u32, 0), fee_extra.is_export);
    try std.testing.expectEqual(@as(u32, 1), fee_extra.params_len);
    try std.testing.expect(!fee_extra.ret_type.isNone());

    const proc_extra = tree.extraData(fujin.ast.FnDeclExtra, tree.nodeData(decls[3]).lhs);
    try std.testing.expectEqualStrings("process", tree.tokenSlice(proc_extra.name_token));
    try std.testing.expectEqual(@as(u32, 1), proc_extra.is_export);
    try std.testing.expect(proc_extra.ret_type.isNone());
}

test "06_union.fjc tagged union and match arms" {
    const gpa = std.testing.allocator;
    const source = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        samples_dir ++ "/06_union.fjc",
        gpa,
        .limited(64 * 1024),
    );
    defer gpa.free(source);

    var tree = try parseAndCheckNoErrors(gpa, source);
    defer tree.deinit(gpa);

    const decls = tree.rootDecls();
    const task_type: fujin.NodeIndex = @enumFromInt(tree.nodeData(decls[0]).rhs);
    try std.testing.expectEqual(fujin.Node.Tag.type_union, tree.nodeTag(task_type));
    const variants_data = tree.nodeData(task_type);
    try std.testing.expectEqual(@as(u32, 3), variants_data.rhs);

    const result_of_body: fujin.NodeIndex = @enumFromInt(tree.nodeData(decls[2]).rhs);
    const body_data = tree.nodeData(result_of_body);
    const stmts = tree.extraNodeSlice(body_data.lhs, body_data.rhs);
    try std.testing.expectEqual(@as(usize, 1), stmts.len);
    try std.testing.expectEqual(fujin.Node.Tag.match_stmt, tree.nodeTag(stmts[0]));

    const arms_range = tree.extraData(fujin.ast.ExtraRange, tree.nodeData(stmts[0]).rhs);
    try std.testing.expectEqual(@as(u32, 3), arms_range.len);
}

test "10_import_export.fjc named import list" {
    const gpa = std.testing.allocator;
    const source = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        samples_dir ++ "/10_import_export.fjc",
        gpa,
        .limited(64 * 1024),
    );
    defer gpa.free(source);

    var tree = try parseAndCheckNoErrors(gpa, source);
    defer tree.deinit(gpa);

    const import_node = tree.rootDecls()[0];
    try std.testing.expectEqual(fujin.Node.Tag.import_decl, tree.nodeTag(import_node));
    const data = tree.nodeData(import_node);
    const extra = tree.extraData(fujin.ast.ImportDeclExtra, data.lhs);
    const names = tree.extraTokenSlice(extra.items_start, extra.items_len);
    try std.testing.expectEqual(@as(usize, 2), names.len);
    try std.testing.expectEqualStrings("User", tree.tokenSlice(names[0]));
    try std.testing.expectEqualStrings("hasEmail", tree.tokenSlice(names[1]));
    try std.testing.expectEqualStrings("\"./02_simple_type.fjc\"", tree.tokenSlice(@enumFromInt(data.rhs)));
}

test "parse all code snippets from docs/lang" {
    const gpa = std.testing.allocator;

    const snippets = [_][]const u8{
        // values.md: Decision + match
        \\type Decision = { kind: "pay", amount: u128 } | { kind: "deny", code: u16 }
        \\
        \\function approved(d: Decision): u128 {
        \\    match (d.kind) {
        \\        "pay" => { return d.amount }
        \\        "deny" => { return 0 }
        \\    }
        \\}
        ,
        // values.md: U256/I256 + elapsed32 with hex literal
        \\type U256 = { limbs: u64[4] }
        \\type I256 = { limbs: u64[4] }
        \\
        \\function elapsed32(now: u32, last: u32): u32 {
        \\    if (now >= last) {
        \\        return now - last
        \\    }
        \\    return (0xffffffff - last) + now + 1
        \\}
        ,
        // functions.md: math.fjc + sum.fjc
        \\import { capped } from "./math.fjc"
        \\
        \\export function sum(items: u128[8], count: u32, limit: u128): u128 {
        \\    if (count > 8) {
        \\        reject(1)
        \\    }
        \\    let total: u128 = 0
        \\    for (i in 0..count) {
        \\        total += capped(items[i], limit)
        \\    }
        \\    return total
        \\}
        ,
        // contracts.md: vesting schedule + state + limitOf
        \\type Claim = { id: u64 }
        \\type Receipt = { id: u64, paid: u128 }
        \\type Schedule = {
        \\    owner: Address
        \\    start: u64
        \\    duration: u64
        \\    total: u128
        \\    released: u128
        \\}
        \\
        \\function vested(s: Schedule, now: u64): u128 {
        \\    if (now < s.start) {
        \\        return 0
        \\    }
        \\    const elapsed = now - s.start
        \\    if (elapsed >= s.duration) {
        \\        return s.total
        \\    }
        \\    return mulDiv(s.total, u128(elapsed), u128(s.duration))
        \\}
        \\
        \\function limitOf(owner: Address): u128 {
        \\    const saved = readLimit(owner)
        \\    if (saved == null) {
        \\        return 0
        \\    }
        \\    return saved
        \\}
        \\
        \\export function process(msg: Claim) {
        \\    let s: Schedule = loadSchedule()
        \\    if (sender() != s.owner) {
        \\        reject(1)
        \\    }
        \\    const available = vested(s, blockTime())
        \\    if (available <= s.released) {
        \\        reject(2)
        \\    }
        \\    const due = available - s.released
        \\    s.released = available
        \\    saveSchedule(s)
        \\    pay(s.owner, due)
        \\    const receipt: Receipt = { id: msg.id, paid: due }
        \\    emit(s.owner, receipt)
        \\}
        ,
    };

    for (snippets) |src| {
        var tree = try parseAndCheckNoErrors(gpa, src);
        defer tree.deinit(gpa);
    }
}

test "operator precedence matches docs/lang/values.md" {
    const gpa = std.testing.allocator;
    const src =
        \\function prec(a: u32, b: u32, c: u32, d: u32): bool {
        \\    const x = a + b * c
        \\    const y = a & b ^ c | d
        \\    const z = !true || a < b && c == d
        \\    return z
        \\}
    ;
    var tree = try parseAndCheckNoErrors(gpa, src);
    defer tree.deinit(gpa);

    const dumped = try fujin.dumpAlloc(gpa, &tree);
    defer gpa.free(dumped);

    // `a + (b * c)`: root binary op is `+`, rhs is `*`
    const body: fujin.NodeIndex = @enumFromInt(tree.nodeData(tree.rootDecls()[0]).rhs);
    const stmts = tree.extraNodeSlice(tree.nodeData(body).lhs, tree.nodeData(body).rhs);

    const x_expr: fujin.NodeIndex = @enumFromInt(tree.nodeData(stmts[0]).rhs);
    try std.testing.expectEqual(fujin.Node.Tag.binary, tree.nodeTag(x_expr));
    try std.testing.expectEqualStrings("+", tree.tokenSlice(tree.nodeMainToken(x_expr)));
    const x_rhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(x_expr).rhs);
    try std.testing.expectEqual(fujin.Node.Tag.binary, tree.nodeTag(x_rhs));
    try std.testing.expectEqualStrings("*", tree.tokenSlice(tree.nodeMainToken(x_rhs)));

    // `((a & b) ^ c) | d`: root is `|`, lhs is `^`, lhs.lhs is `&`
    const y_expr: fujin.NodeIndex = @enumFromInt(tree.nodeData(stmts[1]).rhs);
    try std.testing.expectEqualStrings("|", tree.tokenSlice(tree.nodeMainToken(y_expr)));
    const y_lhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(y_expr).lhs);
    try std.testing.expectEqualStrings("^", tree.tokenSlice(tree.nodeMainToken(y_lhs)));
    const y_lhs_lhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(y_lhs).lhs);
    try std.testing.expectEqualStrings("&", tree.tokenSlice(tree.nodeMainToken(y_lhs_lhs)));

    // `(!true) || ((a < b) && (c == d))`
    const z_expr: fujin.NodeIndex = @enumFromInt(tree.nodeData(stmts[2]).rhs);
    try std.testing.expectEqualStrings("||", tree.tokenSlice(tree.nodeMainToken(z_expr)));
    const z_lhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(z_expr).lhs);
    try std.testing.expectEqual(fujin.Node.Tag.unary, tree.nodeTag(z_lhs));
    try std.testing.expectEqualStrings("!", tree.tokenSlice(tree.nodeMainToken(z_lhs)));
    const z_rhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(z_expr).rhs);
    try std.testing.expectEqualStrings("&&", tree.tokenSlice(tree.nodeMainToken(z_rhs)));
    const z_rhs_lhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(z_rhs).lhs);
    try std.testing.expectEqualStrings("<", tree.tokenSlice(tree.nodeMainToken(z_rhs_lhs)));
    const z_rhs_rhs: fujin.NodeIndex = @enumFromInt(tree.nodeData(z_rhs).rhs);
    try std.testing.expectEqualStrings("==", tree.tokenSlice(tree.nodeMainToken(z_rhs_rhs)));

    try std.testing.expect(dumped.len > 0);
}

test "control flow: bare return, else-if, break, continue, string enum" {
    const gpa = std.testing.allocator;
    const src =
        \\type Status = "open" | "closed"
        \\
        \\function check(n: u32) {
        \\    for (i in 0..n) {
        \\        if (i == 0) {
        \\            continue
        \\        } else if (i == 5) {
        \\            break
        \\        } else {
        \\            return
        \\        }
        \\    }
        \\}
    ;
    var tree = try parseAndCheckNoErrors(gpa, src);
    defer tree.deinit(gpa);
}

test "negative: chained comparisons are rejected" {
    const gpa = std.testing.allocator;
    const cases = [_][]const u8{
        \\function bad(a: u32, b: u32, c: u32): bool {
        \\    return a < b < c
        \\}
        ,
        \\function bad(a: u32, b: u32, c: u32): bool {
        \\    return a == b == c
        \\}
        ,
    };

    for (cases) |src| {
        var tree = try fujin.parse(gpa, src);
        defer tree.deinit(gpa);
        try std.testing.expect(tree.hasErrors());
        try std.testing.expectEqual(fujin.Diagnostic.Tag.chained_comparison_forbidden, tree.diagnostics.items[0].tag);
    }
}

test "negative: syntax diagnostics without panics" {
    const gpa = std.testing.allocator;

    const cases = [_]struct { src: []const u8, expected: fujin.Diagnostic.Tag }{
        .{
            .src =
            \\function f() {
            \\    const x: u32
            \\}
            ,
            .expected = .expected_initializer,
        },
        .{
            .src = "function f(x) {}",
            .expected = .expected_param_type,
        },
        .{
            .src =
            \\function f() {
            \\    const a = 1 const b = 2
            \\}
            ,
            .expected = .expected_stmt_newline,
        },
        .{
            .src =
            \\function f() {
            \\    const x = 0x
            \\}
            ,
            .expected = .invalid_token,
        },
    };

    for (cases) |case| {
        var tree = try fujin.parse(gpa, case.src);
        defer tree.deinit(gpa);
        try std.testing.expect(tree.hasErrors());
        try std.testing.expectEqual(case.expected, tree.diagnostics.items[0].tag);
    }
}

test "negative: max nesting depth limit is enforced" {
    const gpa = std.testing.allocator;
    const src =
        \\function deep(): u32 {
        \\    return (((((((((1)))))))))
        \\}
    ;
    var tree = try fujin.parseWithOptions(gpa, src, .{ .max_depth = 4 });
    defer tree.deinit(gpa);
    try std.testing.expect(tree.hasErrors());
    try std.testing.expectEqual(fujin.Diagnostic.Tag.max_nesting_depth_exceeded, tree.diagnostics.items[0].tag);
}
