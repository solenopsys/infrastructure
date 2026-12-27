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
};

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
    const compiler = args.next() orelse return error.MissingCompiler;
    const runtime = args.next() orelse return error.MissingRuntime;
    const host_tools = args.next() orelse return error.MissingHostTools;
    const op = args.next() orelse return error.ExpectedBuild;

    const dir = args.next() orelse ".";
    const mode = args.next() orelse "all";
    const all = std.mem.eql(u8, mode, "all");
    const routines = std.mem.eql(u8, mode, "routine");
    const out = try std.fmt.allocPrint(gpa, "{s}/zig-out/z", .{dir});
    var b: Build = .{ .io = init.io, .gpa = gpa, .dir = dir, .out = out };
    const tree = try b.parse("build.sz");
    const script_info = try script.parse(tree);
    if (std.mem.eql(u8, op, "describe")) {
        const package = script_info.package orelse return error.MissingPackage;
        var data: std.Io.Writer.Allocating = .init(gpa);
        const w = &data.writer;
        try w.writeAll("{\"package\":");
        try script.literal(gpa, tree, package, w);
        try w.writeAll(",\"manifest\":");
        try std.json.Stringify.value(tree.getNodeSource(package), .{}, w);
        try w.writeAll(",\"native\":");
        try std.json.Stringify.value(script_info.native, .{}, w);
        try w.writeByte('}');
        return std.Io.File.stdout().writeStreamingAll(b.io, data.written());
    }
    const preview = std.mem.eql(u8, op, "plan");
    if (!preview and !std.mem.eql(u8, op, "build")) return error.ExpectedBuild;
    const js = try script.emit(gpa, tree);
    try cwd.createDirPath(b.io, out);
    const plan = try b.fmt("{s}/build.js", .{out});
    try cwd.writeFile(b.io, .{ .sub_path = plan, .data = js });
    const json = try b.run(&.{ runtime, plan });
    if (preview) return std.Io.File.stdout().writeStreamingAll(b.io, json);
    const jobs = (try std.json.parseFromSliceLeaky(struct { jobs: []script.Job }, gpa, json, .{
        .ignore_unknown_fields = true,
    })).jobs;
    const graph = jobs.len == 1 and jobs[0].kind == .graph;
    if (script_info.native != null and (graph or (!all and !routines))) {
        var cmd: std.ArrayList(Str) = .empty;
        try cmd.appendSlice(gpa, &.{ "python3", try b.fmt("{s}/graph.py", .{host_tools}), compiler, runtime, dir });
        try cmd.append(gpa, if (all) jobs[0].name else mode);
        while (args.next()) |arg| try cmd.append(gpa, arg);
        var child = try std.process.spawn(b.io, .{ .argv = cmd.items });
        switch (try child.wait(b.io)) {
            .exited => |status| if (status == 0) return,
            else => {},
        }
        return error.BuildStepFailed;
    }
    var optimize: ?Str = null;
    if (args.next()) |arg| {
        const prefix = "-Doptimize=";
        if (!std.mem.startsWith(u8, arg, prefix) or args.next() != null) return error.InvalidBuildMode;
        const value = arg[prefix.len..];
        const level = std.builtin.Optimize.fromString(value) orelse return error.InvalidOptimization;
        optimize = try b.fmt("-O{s}", .{@tagName(level)});
    }
    var count: usize = 0;
    var names: std.StringHashMap(void) = .init(gpa);
    for (jobs) |job| {
        if (job.name.len == 0 or job.name[0] == '-' or !validPath(job.source)) return error.InvalidJob;
        for (job.name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return error.InvalidName;
        if ((try names.getOrPut(job.name)).found_existing) return error.DuplicateJob;
        const testing = job.kind == .tests;
        const executable = job.kind == .executable;
        if (!all and !std.mem.eql(u8, mode, if (job.kind == .routine) "routine" else if (testing) "test" else if (executable) "exe" else "lib")) continue;
        if (!std.mem.endsWith(u8, job.source, ".nz")) return error.ExpectedNativeSource;
        const src = try b.fmt("{s}/{s}", .{ dir, job.source });
        const artifact = switch (job.kind) {
            .graph => return error.InvalidGraphJob,
            .routine => {
                const hash = try b.run(&.{ "python3", try b.fmt("{s}/routine.py", .{host_tools}), "build", compiler, src, out, job.name });
                std.debug.print("Z routine {s} -> {s}", .{ job.name, hash });
                count += 1;
                continue;
            },
            .staticLib => try b.fmt("{s}/lib{s}.a", .{ out, job.name }),
            .sharedLib => try b.fmt("{s}/lib{s}.so", .{ out, job.name }),
            .executable, .tests => try b.fmt("{s}/{s}", .{ out, job.name }),
        };
        std.debug.print("Z {s} -> {s}\n", .{ @tagName(job.kind), artifact });
        var cmd: std.ArrayList(Str) = .empty;
        try cmd.appendSlice(gpa, &.{ compiler, if (testing) "test" else if (executable) "build-exe" else "build-lib", src, "-fno-llvm", "-fno-lld", "--name", job.name, try b.fmt("-femit-bin={s}", .{artifact}) });
        if (optimize) |flag| try cmd.append(gpa, flag);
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
