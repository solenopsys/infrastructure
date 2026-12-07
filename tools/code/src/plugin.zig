const std = @import("std");
const service = @import("code").service;
const abi = @import("plugin_abi");

extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;

fn call(request_ptr: [*]const u8, request_len: usize, response_ptr: *[*]u8, response_len: *usize) callconv(.c) c_int {
    const allocator = std.heap.page_allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parsed = std.json.parseFromSlice(std.json.Value, a, request_ptr[0..request_len], .{}) catch return 1;
    const request = parsed.value;
    if (!isStringField(request, "plugin", "code")) return 2;
    const method = stringField(request, "method") orelse return 3;

    var io_threaded = std.Io.Threaded.init(allocator, .{});
    defer io_threaded.deinit();
    const io = io_threaded.io();
    const workdir = payloadString(request, "workdir") orelse ".";
    const key = payloadString(request, "key") orelse if (getenv("MOSAIC_KEY")) |value| std.mem.span(value) else "";
    var ctx = service.Context.open(allocator, io, workdir, key) catch |err| return writeError(allocator, response_ptr, response_len, err);
    defer ctx.deinit();

    const result = dispatch(&ctx, allocator, method, request) catch |err| return writeError(allocator, response_ptr, response_len, err);
    defer allocator.free(result);
    return writeResponse(allocator, response_ptr, response_len, .{ .output = result });
}

fn dispatch(ctx: *service.Context, allocator: std.mem.Allocator, method: []const u8, request: std.json.Value) ![]u8 {
    if (std.mem.eql(u8, method, "init")) {
        const default_socket = if (getenv("PTAH_BLOCK_SOCKET")) |value| std.mem.span(value) else "";
        try service.initialize(ctx, allocator, payloadString(request, "store") orelse payloadString(request, "mosaicUrl") orelse default_socket);
    } else if (std.mem.eql(u8, method, "add")) {
        const paths = try stringArray(allocator, request, "paths");
        defer allocator.free(paths);
        try service.addFiles(ctx, allocator, paths);
    } else if (std.mem.eql(u8, method, "remove") or std.mem.eql(u8, method, "rm")) {
        const paths = try stringArray(allocator, request, "paths");
        defer allocator.free(paths);
        try service.removeFiles(ctx, allocator, paths);
    } else if (std.mem.eql(u8, method, "status")) {
        try service.status(ctx, allocator);
    } else if (std.mem.eql(u8, method, "commit")) {
        try service.commit(ctx, allocator, try requiredString(request, "message"));
    } else if (std.mem.eql(u8, method, "log")) {
        try service.showLog(ctx, allocator);
    } else if (std.mem.eql(u8, method, "verify")) {
        try service.verifyRoot(ctx, allocator, try requiredString(request, "hash"));
    } else if (std.mem.eql(u8, method, "checkout") or std.mem.eql(u8, method, "pull")) {
        try service.checkout(ctx, allocator, try requiredString(request, "hash"));
    } else if (std.mem.eql(u8, method, "reset")) {
        try service.reset(ctx, allocator);
    } else {
        return error.UnknownMethod;
    }
    return ctx.takeOutput();
}

fn writeError(allocator: std.mem.Allocator, response_ptr: *[*]u8, response_len: *usize, err: anyerror) c_int {
    return writeResponse(allocator, response_ptr, response_len, .{ .@"error" = @errorName(err) });
}

fn writeResponse(allocator: std.mem.Allocator, response_ptr: *[*]u8, response_len: *usize, value: anytype) c_int {
    const response = std.json.Stringify.valueAlloc(allocator, value, .{}) catch return 10;
    response_ptr.* = response.ptr;
    response_len.* = response.len;
    return 0;
}

fn freeResponse(response_ptr: [*]u8, response_len: usize) callconv(.c) void {
    std.heap.page_allocator.free(response_ptr[0..response_len]);
}

fn objectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    return switch (value) {
        .object => |object| object.get(key),
        else => null,
    };
}

fn payloadField(value: std.json.Value, key: []const u8) ?std.json.Value {
    const payload = objectField(value, "payload") orelse return null;
    return objectField(payload, key);
}

fn stringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .string => |text| text,
        else => null,
    };
}

fn payloadString(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = payloadField(value, key) orelse return null;
    return switch (field) {
        .string => |text| text,
        else => null,
    };
}

fn requiredString(value: std.json.Value, key: []const u8) ![]const u8 {
    return payloadString(value, key) orelse error.MissingField;
}

fn isStringField(value: std.json.Value, key: []const u8, expected: []const u8) bool {
    const actual = stringField(value, key) orelse return false;
    return std.mem.eql(u8, actual, expected);
}

fn stringArray(allocator: std.mem.Allocator, value: std.json.Value, key: []const u8) ![]const []const u8 {
    const field = payloadField(value, key) orelse return error.MissingField;
    if (field != .array) return error.InvalidField;
    const result = try allocator.alloc([]const u8, field.array.items.len);
    errdefer allocator.free(result);
    for (field.array.items, 0..) |item, index| {
        result[index] = switch (item) {
            .string => |text| text,
            else => return error.InvalidField,
        };
    }
    return result;
}

const descriptor = abi.Plugin{
    .abi_version = abi.abi_version,
    .name = "code",
    .call = call,
    .free_response = freeResponse,
};

pub export fn organic_plugin_v1() callconv(.c) *const abi.Plugin {
    return &descriptor;
}
