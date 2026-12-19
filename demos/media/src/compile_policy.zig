// Build-host tool. Only the zRun artifact and VM are needed on Revolution.
const std = @import("std");
const zrun = @import("zrun");
const ts = @import("transplit");
pub fn main(init: std.process.Init) !void {
    var args = std.process.Args.Iterator.init(init.minimal.args);
    defer args.deinit();
    _ = args.next();
    const input = args.next() orelse return error.NoSource;
    const output = args.next() orelse return error.NoOutput;
    const a = init.arena.allocator();
    const dir = std.Io.Dir.cwd();
    const source = try dir.readFileAlloc(init.io, input, a, .limited(1024 * 1024));
    const js = try ts.transpile(source, .ts, a);
    const program = try zrun.compiler.compile(a, js);
    const unit = try zrun.artifact.unitFromProgram(a, program);
    try dir.writeFile(init.io, .{ .sub_path = output, .data = try zrun.artifact.encode(a, unit) });
}
