//! Small request/response protocol shared by Ptah, its clients, and Projector.
//! One Unix stream connection carries one operation. Header: "MB", version,
//! opcode, big-endian u32 payload length. Replies use status instead of opcode.
const std = @import("std");

const c = struct {
    extern "c" fn socket(c_int, c_int, c_int) c_int;
    extern "c" fn connect(c_int, *const SockAddr, u32) c_int;
    extern "c" fn bind(c_int, *const SockAddr, u32) c_int;
    extern "c" fn listen(c_int, c_int) c_int;
    extern "c" fn accept(c_int, ?*SockAddr, ?*u32) c_int;
    extern "c" fn chmod([*:0]const u8, c_uint) c_int;
    extern "c" fn chown([*:0]const u8, c_uint, c_uint) c_int;
    extern "c" fn read(c_int, [*]u8, usize) isize;
    extern "c" fn send(c_int, [*]const u8, usize, c_int) isize;
    extern "c" fn close(c_int) c_int;
};

const SockAddr = extern struct { family: u16, path: [108]u8 };
const AF_UNIX = 1;
const SOCK_STREAM = 1;
pub const max_payload = 1024 * 1024;
pub const Op = enum(u8) { put = 1, get = 2, delete = 3, stats = 4, set_reference = 5, list_references = 6 };
pub const Status = enum(u8) { ok = 0, missing = 1, invalid = 2, failed = 3 };

test "reference metadata has an explicit Unix protocol operation" {
    try std.testing.expectEqual(@as(u8, 5), @backingInt(Op.set_reference));
}

pub const Reply = struct { status: Status, body: []u8 };

fn address(path: []const u8) !SockAddr {
    if (path.len == 0 or path.len >= 108 or std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidSocketPath;
    var addr = std.mem.zeroes(SockAddr);
    addr.family = AF_UNIX;
    @memcpy(addr.path[0..path.len], path);
    return addr;
}

fn writeAll(fd: c_int, bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const count = c.send(fd, bytes[offset..].ptr, bytes.len - offset, 0x4000); // MSG_NOSIGNAL
        if (count <= 0) return error.SocketWriteFailed;
        offset += @intCast(count);
    }
}

fn readAll(fd: c_int, bytes: []u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const count = c.read(fd, bytes[offset..].ptr, bytes.len - offset);
        if (count <= 0) return error.SocketReadFailed;
        offset += @intCast(count);
    }
}

pub fn request(allocator: std.mem.Allocator, path: []const u8, op: Op, payload: []const u8) !Reply {
    if (payload.len > max_payload) return error.PayloadTooLarge;
    const addr = try address(path);
    const fd = c.socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return error.SocketCreateFailed;
    defer _ = c.close(fd);
    if (c.connect(fd, &addr, @sizeOf(SockAddr)) != 0) return error.SocketConnectFailed;
    var header = [_]u8{ 'M', 'B', 1, @backingInt(op), 0, 0, 0, 0 };
    std.mem.writeInt(u32, header[4..8], @intCast(payload.len), .big);
    try writeAll(fd, &header);
    try writeAll(fd, payload);
    var response_header: [8]u8 = undefined;
    try readAll(fd, &response_header);
    if (!std.mem.eql(u8, response_header[0..3], "MB\x01")) return error.InvalidSocketReply;
    const status: Status = switch (response_header[3]) {
        0 => .ok,
        1 => .missing,
        2 => .invalid,
        3 => .failed,
        else => return error.InvalidSocketReply,
    };
    const length = std.mem.readInt(u32, response_header[4..8], .big);
    if (length > max_payload) return error.InvalidSocketReply;
    const body = try allocator.alloc(u8, length);
    errdefer allocator.free(body);
    try readAll(fd, body);
    return .{ .status = status, .body = body };
}

pub const Handler = *const fn (context: *anyopaque, allocator: std.mem.Allocator, op: Op, payload: []const u8) anyerror!Reply;

pub fn serve(allocator: std.mem.Allocator, path: []const u8, group_id: u32, context: *anyopaque, handler: Handler) !void {
    const addr = try address(path);
    const path_z = try allocator.dupeSentinel(u8, path, 0);
    defer allocator.free(path_z);
    const fd = c.socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return error.SocketCreateFailed;
    defer _ = c.close(fd);
    if (c.bind(fd, &addr, @sizeOf(SockAddr)) != 0) return error.SocketBindFailed;
    if (c.chown(path_z, @as(u32, @bitCast(@as(i32, -1))), group_id) != 0) return error.SocketChownFailed;
    if (c.chmod(path_z, 0o660) != 0) return error.SocketChmodFailed;
    if (c.listen(fd, 128) != 0) return error.SocketListenFailed;
    while (true) {
        const client = c.accept(fd, null, null);
        if (client < 0) continue;
        handleConnection(allocator, client, context, handler) catch {};
        _ = c.close(client);
    }
}

fn handleConnection(allocator: std.mem.Allocator, fd: c_int, context: *anyopaque, handler: Handler) !void {
    var header: [8]u8 = undefined;
    try readAll(fd, &header);
    if (!std.mem.eql(u8, header[0..3], "MB\x01")) return;
    const op: Op = switch (header[3]) {
        1 => .put,
        2 => .get,
        3 => .delete,
        4 => .stats,
        5 => .set_reference,
        6 => .list_references,
        else => return,
    };
    const length = std.mem.readInt(u32, header[4..8], .big);
    if (length > max_payload) return;
    const payload = try allocator.alloc(u8, length);
    defer allocator.free(payload);
    try readAll(fd, payload);
    const reply = handler(context, allocator, op, payload) catch Reply{ .status = .failed, .body = &.{} };
    defer if (reply.body.len != 0) allocator.free(reply.body);
    var response_header = [_]u8{ 'M', 'B', 1, @backingInt(reply.status), 0, 0, 0, 0 };
    std.mem.writeInt(u32, response_header[4..8], @intCast(reply.body.len), .big);
    try writeAll(fd, &response_header);
    try writeAll(fd, reply.body);
}
