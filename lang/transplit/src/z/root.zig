const std = @import("std");
pub const lexer = @import("lexer.zig");
pub const ast = @import("ast.zig");
pub const parser = @import("parser.zig");
pub const check = @import("check.zig");
pub const emit_js = @import("emit_js.zig");

pub const Profile = ast.Profile;
pub const EmitOptions = emit_js.EmitOptions;

pub const TranspileResult = struct {
    code: []u8,
};

pub fn parse(allocator: std.mem.Allocator, source: []const u8, profile: Profile) !ast.Program {
    var p = parser.Parser.init(allocator, source, profile);
    return p.parseProgram();
}

pub fn transpile(
    allocator: std.mem.Allocator,
    source: []const u8,
    profile: Profile,
    opts: EmitOptions,
) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var p = parser.Parser.init(a, source, profile);
    const prog = p.parseProgram() catch |err| {
        std.debug.print("z parse error at {d}:{d}: {s}\n", .{ p.diag.line, p.diag.col, p.diag.message });
        return err;
    };

    var checker = check.Checker.init(a);
    checker.check(prog) catch |err| {
        std.debug.print("z check error at {d}:{d}: {s}\n", .{ checker.diag.line, checker.diag.col, checker.diag.message });
        return err;
    };

    var emitter = emit_js.Emitter.init(a, opts);
    const js = try emitter.emit(prog);
    return allocator.dupe(u8, js);
}

test "sz: functions, types, loops, orelse, errors, match" {
    const gpa = std.testing.allocator;
    const src =
        \\type Order {
        \\    id: string
        \\    amount: u64
        \\}
        \\
        \\union Task {
        \\    pending { id: u64 }
        \\    done { id: u64, result: i32 }
        \\}
        \\
        \\error CalcError {
        \\    zero
        \\}
        \\
        \\fn safeDiv(a: i32, b: i32) CalcError!i32 {
        \\    if (b == 0) {
        \\        return error.zero
        \\    }
        \\    return a / b
        \\}
        \\
        \\fn run() {
        \\    var sum = 0
        \\    for (i in 0..5) {
        \\        sum += i
        \\    }
        \\    const q = safeDiv(10, 0) catch 42
        \\    const task = Task.done { id: 1, result: q }
        \\    const res = match (task) {
        \\        .pending => 0,
        \\        .done(v) => v.result,
        \\    }
        \\    const label = `sum=${sum},res=${res}`
        \\    return label orelse "none"
        \\}
    ;

    const js = try transpile(gpa, src, .sz, .{});
    defer gpa.free(js);

    try std.testing.expect(std.mem.indexOf(u8, js, "function safeDiv(a, b)") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "__zerr: \"zero\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "kind: \"done\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "for (let i = 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "`sum=${sum},res=${res}`") != null);
}

test "xz: JSX compilation for Converged Native" {
    const gpa = std.testing.allocator;
    const src =
        \\pub fn Counter(props) {
        \\    const handleClick = fn() {
        \\        inc(1)
        \\    }
        \\    return (
        \\        <div class="card" style="display: flex" data-id="c1">
        \\            <h2>{props.title}</h2>
        \\            <button id="b1" onClick={handleClick} disabled>Go</button>
        \\            <><Badge count={props.count} /></>
        \\        </div>
        \\    )
        \\}
    ;

    const js = try transpile(gpa, src, .xz, .{ .jsx_factory = "__h" });
    defer gpa.free(js);

    try std.testing.expect(std.mem.indexOf(u8, js, "__h(\"div\", { class: \"card\", style: \"display: flex\", \"data-id\": \"c1\" }") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "__h(\"button\", { id: \"b1\", onClick: handleClick, disabled: true }, [\"Go\"])") != null);
    try std.testing.expect(std.mem.indexOf(u8, js, "__h(null, null, [__h(Badge, { count: props.count }, [])])") != null);

    const react_js = try transpile(gpa, "fn f() { return <><input type=\"text\" /><span>Hi</span></> }", .xz, .{ .jsx_factory = "React.createElement" });
    defer gpa.free(react_js);
    try std.testing.expect(std.mem.indexOf(u8, react_js, "React.createElement(React.Fragment, null, React.createElement(\"input\", { type: \"text\" }), React.createElement(\"span\", null, \"Hi\"))") != null);
}

test "cz: profile rejects while, float, jsx, async" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectError(error.DisallowedInProfile, parse(a, "pub fn f() void { while (true) {} }", .cz));
    try std.testing.expectError(error.DisallowedInProfile, parse(a, "pub fn f() void { const x = 3.14 }", .cz));
    try std.testing.expectError(error.DisallowedInProfile, parse(a, "pub async fn f() void {}", .cz));
    try std.testing.expectError(error.DisallowedInProfile, parse(a, "pub fn f() void { const x = <div /> }", .cz));
}

test "sz: exhaustive match enforces all variants and forbids wildcard else on closed enum/union" {
    const gpa = std.testing.allocator;

    const ok_src =
        \\enum TransferOutcome {
        \\    transferred,
        \\    rejected,
        \\    pending_ack,
        \\}
        \\
        \\fn handle(outcome: TransferOutcome) i32 {
        \\    return match (outcome) {
        \\        .transferred => 1,
        \\        .rejected => 2,
        \\        .pending_ack => 3,
        \\    }
        \\}
    ;
    const js = try transpile(gpa, ok_src, .sz, .{});
    defer gpa.free(js);

    const missing_variant =
        \\enum TransferOutcome {
        \\    transferred,
        \\    rejected,
        \\    pending_ack,
        \\}
        \\fn handle(outcome: TransferOutcome) i32 {
        \\    return match (outcome) {
        \\        .transferred => 1,
        \\        .rejected => 2,
        \\    }
        \\}
    ;
    try std.testing.expectError(error.NonExhaustiveMatch, transpile(gpa, missing_variant, .sz, .{}));

    const wildcard_else =
        \\union Command {
        \\    put { key: string }
        \\    del { key: string }
        \\    sync
        \\}
        \\fn dispatch(cmd: Command) i32 {
        \\    return match (cmd) {
        \\        .put(p) => 1,
        \\        else => 0,
        \\    }
        \\}
    ;
    try std.testing.expectError(error.WildcardElseOnClosedType, transpile(gpa, wildcard_else, .sz, .{}));

    const unknown_variant =
        \\enum Mode { a, b }
        \\fn f(m: Mode) i32 {
        \\    return match (m) {
        \\        .a => 1,
        \\        .c => 2,
        \\    }
        \\}
    ;
    try std.testing.expectError(error.UnknownVariant, transpile(gpa, unknown_variant, .sz, .{}));
}
