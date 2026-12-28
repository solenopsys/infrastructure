const std = @import("std");
const z = @import("root.zig");

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();

    var file_path: ?[]const u8 = null;
    var inline_code: ?[]const u8 = null;
    var profile: z.Profile = .sz;
    var jsx_factory: []const u8 = "__h";
    var emit_exports = false;

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--sz")) {
            profile = .sz;
        } else if (std.mem.eql(u8, arg, "--xz")) {
            profile = .xz;
        } else if (std.mem.eql(u8, arg, "--cz")) {
            profile = .cz;
        } else if (std.mem.eql(u8, arg, "--exports")) {
            emit_exports = true;
        } else if (std.mem.startsWith(u8, arg, "--jsx-factory=")) {
            jsx_factory = arg["--jsx-factory=".len..];
        } else if (std.mem.eql(u8, arg, "-e")) {
            inline_code = args.next() orelse return error.MissingCodeArg;
        } else if (file_path == null) {
            file_path = arg;
            if (std.mem.endsWith(u8, arg, ".xz")) {
                profile = .xz;
            } else if (std.mem.endsWith(u8, arg, ".cz")) {
                profile = .cz;
            } else if (std.mem.endsWith(u8, arg, ".sz")) {
                profile = .sz;
            }
        } else {
            return error.UnexpectedArgument;
        }
    }

    const source = if (inline_code) |c|
        c
    else if (file_path) |p|
        try std.Io.Dir.cwd().readFileAlloc(init.io, p, gpa, .limited(16 << 20))
    else
        return error.MissingInput;

    const output = try z.transpile(gpa, source, profile, .{
        .jsx_factory = jsx_factory,
        .emit_exports = emit_exports,
    });
    try std.Io.File.stdout().writeStreamingAll(init.io, output);
}
