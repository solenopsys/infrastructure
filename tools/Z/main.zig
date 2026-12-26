const std = @import("std");
const Ast = @import("root.zig").Ast;
const script = @import("script.zig");
const Str = []const u8;
const cwd = std.Io.Dir.cwd();

const Build = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    dir: Str,
    out: Str,
    modules: std.StringHashMapUnmanaged(void) = .empty,

    fn fmt(b: *Build, comptime format: Str, args: anytype) !Str {
        return std.fmt.allocPrint(b.gpa, format, args);
    }

    fn parse(b: *Build, file: Str) !Ast {
        const path = try b.fmt("{s}/{s}", .{ b.dir, file });
        const source = try cwd.readFileAllocOptions(b.io, path, b.gpa, .limited(16 << 20), .of(u8), 0);
        const tree = try Ast.parse(b.gpa, source, .{});
        if (tree.errors.len != 0) {
            const err = tree.errors[0];
            const loc = tree.tokenLocation(0, err.token);
            std.debug.print("{s}:{d}:{d}: {s}\n", .{ path, loc.line + 1, loc.column + 1, @tagName(err.tag) });
            return error.InvalidSource;
        }
        return tree;
    }

    fn run(b: *Build, argv: []const Str) !Str {
        const result = try std.process.run(b.gpa, b.io, .{ .argv = argv });
        std.debug.print("{s}", .{result.stderr});
        switch (result.term) {
            .exited => |code| if (code == 0) return result.stdout,
            else => {},
        }
        return error.BuildStepFailed;
    }

    fn outputPath(b: *Build, file: Str) !Str {
        if (!validPath(file)) return error.InvalidPath;
        const path = try b.fmt("{s}/{s}", .{ b.out, file });
        try cwd.createDirPath(b.io, std.fs.path.dirname(path).?);
        return path;
    }

    // Preserve relative directories so nested imports and embedded files resolve
    // from the declaring module, including imports shared by several roots.
    fn lower(b: *Build, file: Str) anyerror!Str {
        const dest = try b.outputPath(try nativePath(b.gpa, file));
        if ((try b.modules.getOrPut(b.gpa, file)).found_existing) return dest;
        const tree = try b.parse(file);
        std.debug.print("Z module {s}\n", .{file});
        var generated: std.Io.Writer.Allocating = .init(b.gpa);
        const w = &generated.writer;
        var start: usize = 0;
        for (tree.tokens.items(.tag), 0..) |tag, i| {
            if (tag != .builtin) continue;
            const t: u32 = @intCast(i);
            const builtin = tree.tokenSlice(t);
            const embed = std.mem.eql(u8, builtin, "@embedFile");
            if (!embed and !std.mem.eql(u8, builtin, "@import")) continue;
            if (tree.tokenTag(t + 2) != .string_literal) return error.ExpectedLiteralImport;
            const path = try std.zig.string_literal.parseAlloc(b.gpa, tree.tokenSlice(t + 2));
            if (!embed and !std.mem.endsWith(u8, path, ".zig") and !std.mem.endsWith(u8, path, ".nz")) continue;
            if (std.fs.path.isAbsolute(path)) return error.AbsoluteImport;
            const dep = try std.fs.path.resolve(b.gpa, &.{ std.fs.path.dirname(file) orelse ".", path });
            if (!validPath(dep)) return error.InvalidImport;
            if (embed) {
                try cwd.copyFile(try b.fmt("{s}/{s}", .{ b.dir, dep }), cwd, try b.outputPath(dep), b.io, .{});
                continue;
            }
            _ = try b.lower(dep);
            try w.writeAll(tree.source[start..tree.tokenStart(t + 2)]);
            try w.print("\"{f}\"", .{std.zig.fmtString(try nativePath(b.gpa, path))});
            start = tree.tokenStart(t + 2) + tree.tokenSlice(t + 2).len;
        }
        try w.writeAll(tree.source[start..]);
        try cwd.writeFile(b.io, .{ .sub_path = dest, .data = generated.written() });
        return dest;
    }
};

fn nativePath(gpa: std.mem.Allocator, path: Str) !Str {
    if (std.mem.endsWith(u8, path, ".zig")) return path;
    if (!std.mem.endsWith(u8, path, ".nz")) return error.ExpectedNativeSource;
    return std.fmt.allocPrint(gpa, "{s}.zig", .{path[0 .. path.len - 3]});
}

fn validPath(path: Str) bool {
    if (path.len == 0 or std.fs.path.isAbsolute(path)) return false;
    var parts = std.mem.tokenizeAny(u8, path, "/\\");
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();
    const runtime = args.next() orelse return error.MissingRuntime;
    const op = args.next() orelse return error.ExpectedBuild;
    if (std.mem.eql(u8, op, "bootstrap")) {
        const project = args.next() orelse return error.MissingProject;
        var bootstrap: Build = .{ .gpa = gpa, .io = init.io, .dir = project, .out = std.fs.path.dirname(runtime) orelse "." };
        const src = try bootstrap.lower("src/main.nz");
        _ = try bootstrap.run(&.{ "zig", "build-exe", src, try bootstrap.fmt("-femit-bin={s}", .{runtime}) });
        return;
    }
    if (!std.mem.eql(u8, op, "build")) return error.ExpectedBuild;
    const dir = args.next() orelse ".";
    const mode = args.next() orelse "all";
    const all = std.mem.eql(u8, mode, "all");
    const exe = std.mem.eql(u8, mode, "exe");
    if ((!all and !exe and !std.mem.eql(u8, mode, "test") and !std.mem.eql(u8, mode, "lib")) or args.next() != null)
        return error.InvalidBuildMode;
    const out = try std.fmt.allocPrint(gpa, "{s}/zig-out/z", .{dir});
    var b: Build = .{ .io = init.io, .gpa = gpa, .dir = dir, .out = out };
    const js = try script.emit(gpa, try b.parse("build.sz"));
    try cwd.createDirPath(b.io, out);
    const plan = try b.fmt("{s}/build.js", .{out});
    try cwd.writeFile(b.io, .{ .sub_path = plan, .data = js });
    const json = try b.run(&.{ runtime, plan });
    const jobs = try std.json.parseFromSliceLeaky([]script.Job, gpa, json, .{});
    var count: usize = 0;
    var names: std.StringHashMap(void) = .init(gpa);
    for (jobs) |job| {
        if (job.name.len == 0 or job.name[0] == '-' or !validPath(job.source)) return error.InvalidJob;
        for (job.name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return error.InvalidName;
        if ((try names.getOrPut(job.name)).found_existing) return error.DuplicateJob;
        const testing = job.kind == .tests;
        const executable = job.kind == .executable;
        if (!all and !std.mem.eql(u8, mode, if (testing) "test" else if (executable) "exe" else "lib")) continue;
        const src = try b.lower(try std.fs.path.resolve(gpa, &.{job.source}));
        const artifact = switch (job.kind) {
            .staticLib => try b.fmt("{s}/lib{s}.a", .{ out, job.name }),
            .sharedLib => try b.fmt("{s}/lib{s}.so", .{ out, job.name }),
            .executable, .tests => try b.fmt("{s}/{s}", .{ out, job.name }),
        };
        std.debug.print("Z {s} -> {s}\n", .{ @tagName(job.kind), artifact });
        var cmd: std.ArrayList(Str) = .empty;
        try cmd.appendSlice(gpa, &.{ "zig", if (testing) "test" else if (executable) "build-exe" else "build-lib", src, "--name", job.name, try b.fmt("-femit-bin={s}", .{artifact}) });
        if (testing) try cmd.append(gpa, "--test-no-exec");
        if (job.libc) try cmd.append(gpa, "-lc");
        if (job.kind == .sharedLib) try cmd.append(gpa, "-dynamic");
        const stdout = try b.run(cmd.items);
        std.debug.print("{s}", .{stdout});
        if (testing) std.debug.print("{s}", .{try b.run(&.{artifact})});
        count += 1;
    }
    if (count == 0) return error.NoMatchingJobs;
}
