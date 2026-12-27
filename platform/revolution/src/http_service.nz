const std = @import("std");
const net = @import("net_abi");
const ipc = @import("ipc_abi");

const header_block_base: ipc.BlockId = 0x2000;
const header_capacity = 4096 + 256;
pub const Page = struct { path: []const u8, body: []const u8 };
pub const Options = struct { port: u16 = 80, page: ?Page = null };
const max_request_header = 4096;
const State = enum { free, receiving, execute, backend, send_header, header, send_body, body, finish, close, closed_wait };
const Client = struct {
    id: u32 = 0,
    state: State = .free,
    closed: bool = false,
    peer_closed: bool = false,
    keep_alive: bool = false,
    request_length: usize = 0,
    request: [max_request_header]u8 = undefined,
    body_block: ipc.BlockId = 0,
    body_offset: u32 = 0,
    body_length: u32 = 0,
    body_source: ipc.ProgramId = ipc.Program.tcp,
    header_length: u32 = 0,
    result_status: u32 = 0,
};
var clients: [net.max_connections]Client = @splat(.{});
var headers: [net.max_connections][header_capacity]u8 align(16) = undefined;
var initialized = false;
var listen_sent = false;
var returns: ipc.MessageRing = .{};

fn send(bus: *net.NetworkBus, client: *const Client, target: ipc.ProgramId, kind: u16, block: ipc.BlockId, offset: u32, length: u32) bool {
    return ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = target, .kind = kind, .connection_id = client.id, .request_id = client.id, .block_id = block, .offset = offset, .length = length });
}
fn findClient(id: u32) ?usize {
    for (&clients, 0..) |*client, index| if (client.state != .free and client.id == id) return index;
    return null;
}
fn returnBlock(message: ipc.Message, target: ipc.ProgramId, kind: u16, status: u32) void {
    // The inbox is consumed only while this local completion queue has room.
    const accepted = returns.push(.{ .source = ipc.Program.http, .target = target, .kind = kind, .connection_id = message.connection_id, .request_id = message.request_id, .block_id = message.block_id, .offset = message.offset, .length = 0, .status = status });
    std.debug.assert(accepted);
}
fn pumpReturns(bus: *net.NetworkBus) void {
    for (0..ipc.queue_capacity) |_| {
        if (returns.head == returns.tail) return;
        if (!ipc.send(&bus.router, returns.messages[returns.head])) return;
        _ = returns.pop();
    }
}
fn prepareHeader(index: usize, status: u16) void {
    const client = &clients[index];
    const reason: []const u8 = switch (status) {
        200 => "OK",
        400 => "Bad Request",
        else => "Internal Server Error",
    };
    if (status != 200) client.keep_alive = false;
    const connection = if (client.keep_alive) "keep-alive" else "close";
    const result = std.fmt.bufPrint(&headers[index], "HTTP/1.1 {d} {s}\r\nContent-Type: application/octet-stream\r\nContent-Length: {d}\r\nConnection: {s}\r\n\r\n", .{ status, reason, client.body_length, connection }) catch unreachable;
    client.header_length = @intCast(result.len);
    client.state = .send_header;
}
fn getPath(bytes: []const u8) ?[]const u8 {
    const end = std.mem.indexOf(u8, bytes, "\r\n") orelse return null;
    const line = bytes[0..end];
    if (!std.mem.startsWith(u8, line, "GET ")) return null;
    const path_end = std.mem.indexOfScalar(u8, line[4..], ' ') orelse return null;
    const version = line[5 + path_end ..];
    if (!std.mem.eql(u8, version, "HTTP/1.1") and !std.mem.eql(u8, version, "HTTP/1.0")) return null;
    return line[4..][0..path_end];
}

fn preparePage(index: usize, page: Page, path: ?[]const u8) void {
    const found = if (path) |value| std.mem.eql(u8, value, page.path) or std.mem.eql(u8, value, "/") else false;
    const status = if (path == null) "400 Bad Request" else if (found) "200 OK" else "404 Not Found";
    const body = if (found) page.body else "";
    const header = std.fmt.bufPrint(&headers[index], "HTTP/1.1 {s}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n", .{ status, body.len }) catch unreachable;
    @memcpy(headers[index][header.len..][0..body.len], body);
    clients[index].header_length = @intCast(header.len + body.len);
    clients[index].state = .send_header;
}

fn requestedKeepAlive(bytes: []const u8) bool {
    const first_end = std.mem.indexOf(u8, bytes, "\r\n") orelse return false;
    const http_11 = std.mem.endsWith(u8, bytes[0..first_end], "HTTP/1.1");
    var keep_alive = http_11;
    var lines = std.mem.splitScalar(u8, bytes[first_end + 2 ..], '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trimEnd(u8, raw_line, "\r");
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..colon], " \t"), "connection")) continue;
        var tokens = std.mem.splitScalar(u8, line[colon + 1 ..], ',');
        while (tokens.next()) |raw_token| {
            const token = std.mem.trim(u8, raw_token, " \t\r");
            if (std.ascii.eqlIgnoreCase(token, "close")) return false;
            if (std.ascii.eqlIgnoreCase(token, "keep-alive")) keep_alive = true;
        }
    }
    return keep_alive;
}
fn processMessage(bus: *net.NetworkBus, message: ipc.Message, page: ?Page) void {
    if (message.flags & ipc.delivery_error != 0) return;
    if (message.kind == ipc.Kind.tcp_connected) {
        for (&clients) |*client| if (client.state == .free) {
            client.* = .{ .id = message.connection_id, .state = .receiving };
            return;
        };
        returnBlock(message, ipc.Program.tcp, ipc.Kind.tcp_close, @backingInt(net.TcpStatus.busy));
        return;
    }
    const index = findClient(message.connection_id) orelse {
        if (message.block_id >= header_block_base and message.block_id < header_block_base + net.max_connections) return;
        if (message.block_id != 0) returnBlock(message, if (message.kind == ipc.Kind.zrun_complete) message.source else ipc.Program.tcp, if (message.kind == ipc.Kind.zrun_complete) ipc.Kind.tcp_send_complete else ipc.Kind.tcp_recycle, @backingInt(net.TcpStatus.invalid_connection));
        return;
    };
    const client = &clients[index];
    switch (message.kind) {
        ipc.Kind.tcp_data => {
            const data = ipc.getBlock(&bus.router, message.block_id, ipc.Program.http, message.offset, message.length) orelse return;
            if (client.state != .receiving) {
                returnBlock(message, ipc.Program.tcp, ipc.Kind.tcp_recycle, 0);
                return;
            }
            if (data.len > client.request.len - client.request_length) {
                returnBlock(message, ipc.Program.tcp, ipc.Kind.tcp_recycle, 0);
                client.body_length = 0;
                prepareHeader(index, 400);
                return;
            }
            @memcpy(client.request[client.request_length..][0..data.len], data);
            client.request_length += data.len;
            const request = client.request[0..client.request_length];
            if (std.mem.indexOf(u8, request, "\r\n\r\n") == null) {
                returnBlock(message, ipc.Program.tcp, ipc.Kind.tcp_recycle, 0);
            } else if (page) |static| {
                returnBlock(message, ipc.Program.tcp, ipc.Kind.tcp_recycle, 0);
                preparePage(index, static, getPath(request));
            } else if (std.mem.eql(u8, getPath(request) orelse "", "/")) {
                client.keep_alive = requestedKeepAlive(request);
                // The backend receives the final RX block and may return any
                // response block up to 1 MiB. HTTP never copies the response body.
                client.body_block = message.block_id;
                client.state = .execute;
            } else {
                returnBlock(message, ipc.Program.tcp, ipc.Kind.tcp_recycle, 0);
                client.keep_alive = false;
                prepareHeader(index, 400);
            }
        },
        ipc.Kind.zrun_complete => {
            client.body_block = message.block_id;
            client.body_offset = message.offset;
            client.body_length = if (message.status == 0) message.length else 0;
            client.body_source = message.source;
            client.result_status = message.status;
            if (client.closed or client.peer_closed) {
                client.result_status = @backingInt(net.TcpStatus.reset);
                client.state = .finish;
            } else if (message.status != 0 or message.length > net.max_send_size or
                ipc.getBlock(&bus.router, message.block_id, ipc.Program.http, message.offset, message.length) == null)
            {
                client.body_length = 0;
                client.result_status = @backingInt(net.TcpStatus.invalid_request);
                prepareHeader(index, 500);
            } else prepareHeader(index, 200);
        },
        ipc.Kind.tcp_send_complete => {
            if (message.block_id == header_block_base + index) {
                if (message.status != 0 or client.closed or client.peer_closed) {
                    client.result_status = if (message.status != 0) message.status else @backingInt(net.TcpStatus.reset);
                    client.keep_alive = false;
                    client.state = .finish;
                } else client.state = if (client.body_length != 0) .send_body else .finish;
            } else {
                client.result_status = message.status;
                if (message.status != 0) client.keep_alive = false;
                client.state = .finish;
                if (message.status == 0) bus.app_status = 0x4854_5450;
            }
        },
        ipc.Kind.tcp_peer_closed => {
            client.peer_closed = true;
            client.keep_alive = false;
            switch (client.state) {
                .receiving => client.state = .close,
                .execute => {
                    client.body_source = ipc.Program.tcp;
                    client.result_status = @backingInt(net.TcpStatus.reset);
                    client.state = .finish;
                },
                .send_header, .send_body => {
                    client.result_status = @backingInt(net.TcpStatus.reset);
                    client.state = .finish;
                },
                else => {}, // Return the outstanding block before closing.
            }
        },
        ipc.Kind.tcp_closed => {
            client.closed = true;
            switch (client.state) {
                .receiving, .close, .closed_wait => client.* = .{},
                .execute => {
                    client.body_source = ipc.Program.tcp;
                    client.result_status = @backingInt(net.TcpStatus.reset);
                    client.state = .finish;
                },
                .send_header, .send_body => {
                    client.result_status = @backingInt(net.TcpStatus.reset);
                    client.state = .finish;
                },
                else => {}, // Wait for the pending backend/TCP block to return.
            }
        },
        else => {},
    }
}
fn pumpClient(bus: *net.NetworkBus, index: usize) void {
    const client = &clients[index];
    switch (client.state) {
        .execute => {
            if (send(bus, client, ipc.Program.zrun, ipc.Kind.zrun_execute, client.body_block, 0, 0)) client.state = .backend;
        },
        .send_header => {
            if (send(bus, client, ipc.Program.tcp, ipc.Kind.tcp_send, header_block_base + @as(u32, @intCast(index)), 0, client.header_length)) client.state = .header;
        },
        .send_body => {
            if (send(bus, client, ipc.Program.tcp, ipc.Kind.tcp_send, client.body_block, client.body_offset, client.body_length)) client.state = .body;
        },
        .finish => {
            if (client.body_block != 0) {
                // Return the original block to its producer, including failures.
                if (!ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = client.body_source, .kind = if (client.body_source == ipc.Program.tcp) ipc.Kind.tcp_recycle else ipc.Kind.tcp_send_complete, .request_id = client.id, .connection_id = client.id, .block_id = client.body_block, .offset = client.body_offset, .length = client.body_length, .status = client.result_status })) return;
                client.body_block = 0;
            }
            if (client.closed) {
                client.* = .{};
            } else if (client.peer_closed) {
                client.state = .close;
            } else if (client.keep_alive) {
                const id = client.id;
                client.* = .{ .id = id, .state = .receiving, .keep_alive = true };
            } else client.state = .close;
        },
        .close => {
            // The state remains until CLOSED so a reused slot cannot receive an
            // old completion. Close is idempotent inside TCP.
            if (send(bus, client, ipc.Program.tcp, ipc.Kind.tcp_close, 0, 0, 0)) client.state = .closed_wait;
        },
        else => {},
    }
}

pub fn poll(bus: *net.NetworkBus, options: Options) bool {
    if (options.page) |page| {
        if (page.body.len > header_capacity - 256) return false;
    }
    if (!initialized) {
        if (!ipc.register(&bus.router, ipc.Program.http)) return false;
        for (&headers, 0..) |*header, index| if (!ipc.registerBlock(&bus.router, header_block_base + @as(u32, @intCast(index)), ipc.Program.http, header, header.len)) return false;
        initialized = true;
    }
    if (!listen_sent) listen_sent = ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_listen, .aux = options.port });
    pumpReturns(bus);
    for (0..ipc.queue_capacity) |_| {
        if ((returns.tail + 1) % ipc.queue_capacity == returns.head) break;
        const message = ipc.receive(&bus.router, ipc.Program.http) orelse break;
        processMessage(bus, message, options.page);
    }
    for (0..clients.len) |index| pumpClient(bus, index);
    pumpReturns(bus);
    return true;
}
