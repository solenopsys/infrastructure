const std = @import("std");
const transplit = @import("transplit");
const abi = @import("plugin_abi");

fn call(request_ptr: [*]const u8, request_len: usize, response_ptr: *[*]u8, response_len: *usize) callconv(.c) c_int {
    const allocator = std.heap.page_allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const arena_allocator = arena.allocator();
    const parsed = std.json.parseFromSlice(std.json.Value, arena_allocator, request_ptr[0..request_len], .{}) catch return 1;
    const request = parsed.value;
    if (!isStringField(request, "plugin", "transplit")) return 2;
    if (!isStringField(request, "method", "transpile")) return 3;
    const payload = objectField(request, "payload") orelse return 4;
    const source = stringField(payload, "source") orelse return 5;
    const loader_name = stringField(payload, "loader") orelse "sz";
    const output = if (std.mem.eql(u8, loader_name, "sz"))
        transplit.z.transpile(arena_allocator, source, .sz, .{}) catch return 7
    else if (std.mem.eql(u8, loader_name, "xz"))
        transplit.z.transpile(arena_allocator, source, .xz, .{}) catch return 7
    else blk: {
        const loader: transplit.options.Loader = if (std.mem.eql(u8, loader_name, "tsx")) .tsx else if (std.mem.eql(u8, loader_name, "jsx")) .jsx else if (std.mem.eql(u8, loader_name, "js")) .js else if (std.mem.eql(u8, loader_name, "ts")) .ts else return 6;
        break :blk transplit.transpile(source, loader, arena_allocator) catch return 7;
    };
    const json = std.json.Stringify.valueAlloc(arena_allocator, .{ .code = output }, .{}) catch return 8;
    const owned = allocator.dupe(u8, json) catch return 9;
    response_ptr.* = owned.ptr;
    response_len.* = owned.len;
    return 0;
}

fn freeResponse(response_ptr: [*]u8, response_len: usize) callconv(.c) void {
    std.heap.page_allocator.free(response_ptr[0..response_len]);
}

const descriptor = abi.Plugin{
    .abi_version = abi.abi_version,
    .name = "transplit",
    .call = call,
    .free_response = freeResponse,
};

pub export fn organic_plugin_v1() callconv(.c) *const abi.Plugin {
    return &descriptor;
}

fn objectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    const object = switch (value) {
        .object => |item| item,
        else => return null,
    };
    return object.get(key);
}

fn stringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .string => |item| item,
        else => null,
    };
}

fn isStringField(value: std.json.Value, key: []const u8, expected: []const u8) bool {
    const actual = stringField(value, key) orelse return false;
    return std.mem.eql(u8, actual, expected);
}
