const std = @import("std");
const service = @import("code").service;

extern "c" fn write(fd: c_int, buffer: [*]const u8, count: usize) isize;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();
    const command = args.next() orelse return usage();

    const key = init.minimal.environ.getPosix("MOSAIC_KEY") orelse "";
    var ctx = try service.Context.open(allocator, init.io, ".", key);
    defer ctx.deinit();

    if (std.mem.eql(u8, command, "init")) {
        const target = args.next() orelse (init.minimal.environ.getPosix("PTAH_BLOCK_SOCKET") orelse "");
        if (args.next() != null) return error.InvalidArguments;
        try service.initialize(&ctx, allocator, target);
    } else if (std.mem.eql(u8, command, "add")) {
        const paths = try remainingArgs(allocator, &args);
        defer allocator.free(paths);
        try service.addFiles(&ctx, allocator, paths);
    } else if (std.mem.eql(u8, command, "rm")) {
        const paths = try remainingArgs(allocator, &args);
        defer allocator.free(paths);
        try service.removeFiles(&ctx, allocator, paths);
    } else if (std.mem.eql(u8, command, "status")) {
        if (args.next() != null) return error.InvalidArguments;
        try service.status(&ctx, allocator);
    } else if (std.mem.eql(u8, command, "commit")) {
        const flag = args.next() orelse return error.MissingCommitMessage;
        if (!std.mem.eql(u8, flag, "-m")) return error.InvalidArguments;
        const message = args.next() orelse return error.MissingCommitMessage;
        if (args.next() != null) return error.InvalidArguments;
        try service.commit(&ctx, allocator, message);
    } else if (std.mem.eql(u8, command, "log")) {
        if (args.next() != null) return error.InvalidArguments;
        try service.showLog(&ctx, allocator);
    } else if (std.mem.eql(u8, command, "verify")) {
        const hash = args.next() orelse return error.MissingCommitHash;
        if (args.next() != null) return error.InvalidArguments;
        try service.verifyRoot(&ctx, allocator, hash);
    } else if (std.mem.eql(u8, command, "pull") or std.mem.eql(u8, command, "checkout")) {
        const hash = args.next() orelse return error.MissingCommitHash;
        if (args.next() != null) return error.InvalidArguments;
        try service.checkout(&ctx, allocator, hash);
    } else if (std.mem.eql(u8, command, "reset")) {
        if (args.next() != null) return error.InvalidArguments;
        try service.reset(&ctx, allocator);
    } else {
        return usage();
    }

    const output = try ctx.takeOutput();
    defer allocator.free(output);
    try writeStdout(output);
}

fn remainingArgs(allocator: std.mem.Allocator, args: *std.process.Args.Iterator) ![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    errdefer paths.deinit(allocator);
    while (args.next()) |path| try paths.append(allocator, path);
    return paths.toOwnedSlice(allocator);
}

fn usage() error{InvalidArguments} {
    std.debug.print("Usage: code init [STORE_URL_OR_SOCKET] | add <file...> | rm <path...> | status | commit -m <message> | log | verify <ROOT_HASH> | pull <ROOT_HASH> | checkout <ROOT_HASH> | reset\n", .{});
    return error.InvalidArguments;
}

fn writeStdout(bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const count = write(1, bytes.ptr + offset, bytes.len - offset);
        if (count <= 0) return error.StdoutWriteFailed;
        offset += @intCast(count);
    }
}
