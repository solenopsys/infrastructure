const std = @import("std");
const xev = @import("xev").Epoll;

const max_request = 64 * 1024;
const max_response = max_request + 512;

const Server = struct {
    loop: *xev.Loop,
    listener: xev.TCP,
    accept_completion: xev.Completion = undefined,
    allocator: std.mem.Allocator,

    fn acceptNext(self: *Server) void {
        self.listener.accept(self.loop, &self.accept_completion, Server, self, accepted);
    }
};

const Connection = struct {
    server: *Server,
    socket: xev.TCP,
    read_completion: xev.Completion = undefined,
    write_completion: xev.Completion = undefined,
    input: [max_request]u8 = undefined,
    input_len: usize = 0,
    output: [max_response]u8 = undefined,
    output_len: usize = 0,
    close_after_write: bool = false,
};

fn accepted(server: ?*Server, loop: *xev.Loop, _: *xev.Completion, result: xev.AcceptError!xev.TCP) xev.CallbackAction {
    const s = server.?;
    s.acceptNext();
    const socket = result catch return .disarm;
    const conn = s.allocator.create(Connection) catch {
        var c: xev.Completion = undefined;
        socket.close(loop, &c, void, null, closedUnowned);
        return .disarm;
    };
    conn.* = .{ .server = s, .socket = socket };
    beginRead(conn);
    return .disarm;
}

fn beginRead(conn: *Connection) void {
    if (conn.input_len == conn.input.len) {
        closeConnection(conn);
        return;
    }
    conn.socket.read(conn.server.loop, &conn.read_completion, .{ .slice = conn.input[conn.input_len..] }, Connection, conn, received);
}

fn received(conn: ?*Connection, _: *xev.Loop, _: *xev.Completion, _: xev.TCP, _: xev.ReadBuffer, result: xev.ReadError!usize) xev.CallbackAction {
    const c = conn.?;
    const n = result catch {
        closeConnection(c);
        return .disarm;
    };
    if (n == 0) {
        closeConnection(c);
        return .disarm;
    }
    c.input_len += n;
    switch (prepareResponse(c)) {
        .incomplete => beginRead(c),
        .ready => c.socket.write(c.server.loop, &c.write_completion, .{ .slice = c.output[0..c.output_len] }, Connection, c, written),
        .invalid => closeConnection(c),
    }
    return .disarm;
}

const ParseState = enum { incomplete, ready, invalid };

fn prepareResponse(conn: *Connection) ParseState {
    const bytes = conn.input[0..conn.input_len];
    const header_end = std.mem.indexOf(u8, bytes, "\r\n\r\n") orelse return .incomplete;
    const line_end = std.mem.indexOf(u8, bytes[0..header_end], "\r\n") orelse return .invalid;
    const request_line = bytes[0..line_end];
    const first_space = std.mem.indexOfScalar(u8, request_line, ' ') orelse return .invalid;
    const rest = request_line[first_space + 1 ..];
    const second_space = std.mem.indexOfScalar(u8, rest, ' ') orelse return .invalid;
    const method = request_line[0..first_space];
    const target = rest[0..second_space];

    var body_len: usize = 0;
    conn.close_after_write = false;
    var it = std.mem.splitSequence(u8, bytes[line_end + 2 .. header_end], "\r\n");
    while (it.next()) |header| {
        if (std.ascii.eqlIgnoreCase(header, "content-length:") or
            (header.len >= 15 and std.ascii.eqlIgnoreCase(header[0..15], "content-length:")))
        {
            const value = std.mem.trim(u8, header[15..], " \t");
            body_len = std.fmt.parseInt(usize, value, 10) catch return .invalid;
        }
        if (header.len >= 11 and std.ascii.eqlIgnoreCase(header[0..11], "connection:")) {
            conn.close_after_write = std.ascii.eqlIgnoreCase(std.mem.trim(u8, header[11..], " \t"), "close");
        }
    }
    if (body_len > max_request - header_end - 4) return .invalid;
    const body_start = header_end + 4;
    if (bytes.len < body_start + body_len) return .incomplete;
    const body = if (body_len != 0) bytes[body_start .. body_start + body_len] else target;
    const connection = if (conn.close_after_write) "close" else "keep-alive";
    const header = std.fmt.bufPrint(&conn.output, "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nConnection: {s}\r\nContent-Length: {d}\r\n\r\n", .{ connection, body.len }) catch return .invalid;
    @memcpy(conn.output[header.len .. header.len + body.len], body);
    conn.output_len = header.len + body.len;
    _ = method;
    return .ready;
}

fn written(conn: ?*Connection, _: *xev.Loop, _: *xev.Completion, _: xev.TCP, _: xev.WriteBuffer, result: xev.WriteError!usize) xev.CallbackAction {
    const c = conn.?;
    const n = result catch {
        closeConnection(c);
        return .disarm;
    };
    if (n < c.output_len) {
        const remainder = c.output[n..c.output_len];
        c.socket.write(c.server.loop, &c.write_completion, .{ .slice = remainder }, Connection, c, written);
        return .disarm;
    }
    if (c.close_after_write) {
        closeConnection(c);
        return .disarm;
    }
    c.input_len = 0;
    beginRead(c);
    return .disarm;
}

fn closeConnection(conn: *Connection) void {
    conn.socket.close(conn.server.loop, &conn.write_completion, Connection, conn, closed);
}

fn closed(conn: ?*Connection, _: *xev.Loop, _: *xev.Completion, _: xev.TCP, _: xev.CloseError!void) xev.CallbackAction {
    const c = conn.?;
    c.server.allocator.destroy(c);
    return .disarm;
}

fn closedUnowned(_: ?*void, _: *xev.Loop, _: *xev.Completion, _: xev.TCP, _: xev.CloseError!void) xev.CallbackAction {
    return .disarm;
}

pub fn main() !void {
    const port: u16 = 8088;

    var loop = try xev.Loop.init(.{});
    defer loop.deinit();
    const address = try std.Io.net.IpAddress.parse("127.0.0.1", port);
    const listener = try xev.TCP.init(address);
    try listener.bind(address);
    try listener.listen(4096);
    var server = Server{ .loop = &loop, .listener = listener, .allocator = std.heap.page_allocator };
    server.acceptNext();
    std.debug.print("HTTP/1.1 plaintext echo listening on http://127.0.0.1:{d} (xev epoll)\n", .{port});
    while (true) try loop.run(.once);
}
