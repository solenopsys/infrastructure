const std = @import("std");
const abi = @import("plugin_abi");

extern "c" fn fork() c_int;
extern "c" fn execvp(file: [*:0]const u8, argv: [*c][*c]const u8) c_int;
extern "c" fn waitpid(pid: c_int, status: *c_int, options: c_int) c_int;
extern "c" fn _exit(status: c_int) noreturn;
extern "c" fn close(fd: c_int) c_int;
extern "c" fn chdir(path: [*:0]const u8) c_int;

fn call(request_ptr: [*]const u8, request_len: usize, response_ptr: *[*]u8, response_len: *usize) callconv(.c) c_int {
    const allocator = std.heap.page_allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parsed = std.json.parseFromSlice(std.json.Value, a, request_ptr[0..request_len], .{}) catch return 1;
    const request = parsed.value;
    if (!isStringField(request, "plugin", "execute")) return 2;
    if (!isStringField(request, "method", "run")) return 3;
    const payload = objectField(request, "payload") orelse return 4;
    const command = stringField(payload, "command") orelse return 5;
    const command_z = std.fmt.allocPrintSentinel(a, "{s}", .{command}, 0) catch return 6;
    const cwd_z = if (stringField(payload, "cwd")) |cwd|
        std.fmt.allocPrintSentinel(a, "{s}", .{cwd}, 0) catch return 6
    else
        null;
    var argv: std.ArrayList(?[*:0]const u8) = .empty;
    argv.append(a, command_z) catch return 7;
    if (arrayField(payload, "args")) |args| {
        for (args) |arg| {
            const value = switch (arg) {
                .string => |text| text,
                else => return 8,
            };
            argv.append(a, std.fmt.allocPrintSentinel(a, "{s}", .{value}, 0) catch return 9) catch return 10;
        }
    }
    argv.append(a, null) catch return 11;
    var stdout_pipe: [2]std.c.fd_t = undefined;
    var stderr_pipe: [2]std.c.fd_t = undefined;
    if (std.c.pipe(&stdout_pipe) != 0) return 12;
    if (std.c.pipe(&stderr_pipe) != 0) {
        _ = close(stdout_pipe[0]);
        _ = close(stdout_pipe[1]);
        return 12;
    }
    const pid = fork();
    if (pid < 0) {
        _ = close(stdout_pipe[0]);
        _ = close(stdout_pipe[1]);
        _ = close(stderr_pipe[0]);
        _ = close(stderr_pipe[1]);
        return 12;
    }
    if (pid == 0) {
        if (cwd_z) |cwd| if (chdir(cwd) != 0) _exit(126);
        _ = close(stdout_pipe[0]);
        _ = close(stderr_pipe[0]);
        if (std.c.dup2(stdout_pipe[1], 1) < 0) _exit(127);
        if (std.c.dup2(stderr_pipe[1], 2) < 0) _exit(127);
        _ = close(stdout_pipe[1]);
        _ = close(stderr_pipe[1]);
        _ = execvp(command_z, @ptrCast(argv.items.ptr));
        _exit(127);
    }
    _ = close(stdout_pipe[1]);
    _ = close(stderr_pipe[1]);

    var stdout_bytes: std.ArrayList(u8) = .empty;
    defer stdout_bytes.deinit(allocator);
    var stderr_bytes: std.ArrayList(u8) = .empty;
    defer stderr_bytes.deinit(allocator);
    var poll_fds = [_]std.posix.pollfd{
        .{ .fd = stdout_pipe[0], .events = std.posix.POLL.IN, .revents = 0 },
        .{ .fd = stderr_pipe[0], .events = std.posix.POLL.IN, .revents = 0 },
    };
    var open_fds: usize = 2;
    while (open_fds > 0) {
        const ready = std.posix.poll(&poll_fds, -1) catch break;
        if (ready == 0) continue;
        for (&poll_fds, 0..) |*poll_fd, index| {
            if (poll_fd.fd < 0) continue;
            if ((poll_fd.revents & (std.posix.POLL.IN | std.posix.POLL.HUP | std.posix.POLL.ERR)) == 0) continue;
            var buffer: [4096]u8 = undefined;
            const count = std.posix.read(poll_fd.fd, &buffer) catch 0;
            if (count == 0) {
                _ = close(poll_fd.fd);
                poll_fd.fd = -1;
                poll_fd.events = 0;
                open_fds -= 1;
                continue;
            }
            if (index == 0) {
                stdout_bytes.appendSlice(allocator, buffer[0..count]) catch return 12;
            } else {
                stderr_bytes.appendSlice(allocator, buffer[0..count]) catch return 12;
            }
        }
    }
    var status: c_int = 0;
    if (waitpid(pid, &status, 0) < 0) return 13;
    const exit_code: i64 = if ((status & 0x7f) == 0) @as(i64, (status >> 8) & 0xff) else -@as(i64, status & 0x7f);
    const response = std.json.Stringify.valueAlloc(allocator, .{
        .exitCode = exit_code,
        .stdout = stdout_bytes.items,
        .stderr = stderr_bytes.items,
    }, .{}) catch return 12;
    response_ptr.* = response.ptr;
    response_len.* = response.len;
    return 0;
}

fn freeResponse(response_ptr: [*]u8, response_len: usize) callconv(.c) void {
    std.heap.page_allocator.free(response_ptr[0..response_len]);
}

const descriptor = abi.Plugin{
    .abi_version = abi.abi_version,
    .name = "execute",
    .call = call,
    .free_response = freeResponse,
};

pub export fn organic_plugin_v1() callconv(.c) *const abi.Plugin {
    return &descriptor;
}

fn objectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    return switch (value) {
        .object => |object| object.get(key),
        else => null,
    };
}

fn arrayField(value: std.json.Value, key: []const u8) ?[]const std.json.Value {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .array => |array| array.items,
        else => null,
    };
}

fn stringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .string => |text| text,
        else => null,
    };
}

fn isStringField(value: std.json.Value, key: []const u8, expected: []const u8) bool {
    const actual = stringField(value, key) orelse return false;
    return std.mem.eql(u8, actual, expected);
}
