//! Thin HTTP/1.1 transport adapter over Revolution's `tcp_stack.zig` backed by `http_app.Engine`.
const std = @import("std");
const net = @import("net_abi");
const ipc = @import("ipc_abi");
const wt = @import("wt-core");
const app = @import("http_app.zig");
const storage = @import("revolution-abi").storage;

const max_req_buf = 8 * storage.kib;
const max_http_headers = 48;
const tx_hdr_block: ipc.BlockId = 0x2000;
const tx_body_block: ipc.BlockId = 0x2001;

var tx_hdr_buf: [4096]u8 align(16) = undefined;
var tx_body_buf: [net.max_send_size]u8 align(16) = undefined;

const ConnState = enum { free, receiving, queued, active, closing };

const Conn = struct {
    id: u32 = 0,
    state: ConnState = .free,
    req_len: usize = 0,
    req: [max_req_buf]u8 = undefined,
    header_end: usize = 0,
    content_length: usize = 0,
};

const TcpSinkCtx = struct {
    server: *Server,
    bus: *net.NetworkBus,
};

pub const Server = struct {
    engine: *app.Engine,
    initialized: bool = false,
    listen_sent: bool = false,
    conns: [net.max_connections]Conn = @splat(.{}),
    active_idx: usize = 0,
    active_id: u32 = 0,
    tx_in_flight: bool = false,
    pending_close: bool = false,
    queued_body_len: u32 = 0,
    header_len: usize = 0,

    pub fn poll(self: *Server, bus: *net.NetworkBus) void {
        if (!self.initialized) {
            if (!ipc.register(&bus.router, ipc.Program.http)) return;
            if (!ipc.registerBlock(&bus.router, tx_hdr_block, ipc.Program.http, &tx_hdr_buf, tx_hdr_buf.len)) return;
            if (!ipc.registerBlock(&bus.router, tx_body_block, ipc.Program.http, &tx_body_buf, tx_body_buf.len)) return;
            self.initialized = true;
        }
        if (!self.listen_sent) {
            if (ipc.send(&bus.router, .{
                .source = ipc.Program.http,
                .target = ipc.Program.tcp,
                .kind = ipc.Kind.tcp_listen,
                .aux = 80,
            })) {
                self.listen_sent = true;
            } else return;
        }

        while (ipc.receive(&bus.router, ipc.Program.http)) |msg| {
            self.onMessage(bus, msg);
        }

        if (self.engine.owner == .http1 and !self.tx_in_flight) {
            var sctx: TcpSinkCtx = .{ .server = self, .bus = bus };
            _ = self.engine.step(makeSink(&sctx));
        }

        if (!self.engine.isBusy() and !self.tx_in_flight) {
            for (&self.conns, 0..) |*c, idx| {
                if (c.state == .queued) {
                    c.state = .active;
                    self.dispatchConn(bus, idx);
                    break;
                }
            }
        }
    }

    fn findConn(self: *Server, id: u32) ?usize {
        for (&self.conns, 0..) |*c, idx| {
            if (c.state != .free and c.id == id) return idx;
        }
        return null;
    }

    fn closeConn(self: *Server, bus: *net.NetworkBus, idx: usize) void {
        const c = &self.conns[idx];
        if (c.state == .free or c.state == .closing) return;
        c.state = .closing;
        _ = ipc.send(&bus.router, .{
            .source = ipc.Program.http,
            .target = ipc.Program.tcp,
            .kind = ipc.Kind.tcp_close,
            .connection_id = c.id,
            .request_id = c.id,
        });
    }

    fn onMessage(self: *Server, bus: *net.NetworkBus, msg: ipc.Message) void {
        if (msg.flags & ipc.delivery_error != 0) return;
        if (msg.kind == ipc.Kind.tcp_connected) {
            for (&self.conns) |*c| {
                if (c.state == .free) {
                    c.* = .{ .id = msg.connection_id, .state = .receiving };
                    return;
                }
            }
            _ = ipc.send(&bus.router, .{
                .source = ipc.Program.http,
                .target = ipc.Program.tcp,
                .kind = ipc.Kind.tcp_close,
                .connection_id = msg.connection_id,
                .status = @backingInt(net.TcpStatus.busy),
            });
            return;
        }

        const idx = self.findConn(msg.connection_id) orelse {
            if (msg.block_id != 0 and msg.block_id != tx_hdr_block and msg.block_id != tx_body_block) {
                _ = ipc.send(&bus.router, .{
                    .source = ipc.Program.http,
                    .target = ipc.Program.tcp,
                    .kind = ipc.Kind.tcp_recycle,
                    .connection_id = msg.connection_id,
                    .request_id = msg.request_id,
                    .block_id = msg.block_id,
                });
            }
            return;
        };
        const c = &self.conns[idx];

        switch (msg.kind) {
            ipc.Kind.tcp_data => {
                const data = ipc.getBlock(&bus.router, msg.block_id, ipc.Program.http, msg.offset, msg.length) orelse return;
                if (c.state == .receiving) {
                    const take = @min(data.len, c.req.len - c.req_len);
                    if (take > 0) {
                        @memcpy(c.req[c.req_len..][0..take], data[0..take]);
                        c.req_len += take;
                    }
                    if (c.header_end == 0) {
                        var hdrs: [max_http_headers]wt.http1_parser.Header = undefined;
                        if (wt.http1_parser.parseRequest(c.req[0..c.req_len], &hdrs, .{ .max_head = max_req_buf, .max_headers = max_http_headers }) catch null) |parsed| {
                            c.header_end = parsed.len;
                            c.content_length = @intCast(@min(parsed.head.content_length orelse 0, max_req_buf));
                        }
                    }
                    if ((c.header_end != 0 and c.req_len >= c.header_end + c.content_length) or c.req_len == c.req.len) {
                        c.state = .queued;
                    }
                }
                _ = ipc.send(&bus.router, .{
                    .source = ipc.Program.http,
                    .target = ipc.Program.tcp,
                    .kind = ipc.Kind.tcp_recycle,
                    .connection_id = msg.connection_id,
                    .request_id = msg.request_id,
                    .block_id = msg.block_id,
                });
            },
            ipc.Kind.tcp_send_complete => {
                if (self.active_id != msg.connection_id) return;
                self.tx_in_flight = false;
                if (msg.status != 0) {
                    self.queued_body_len = 0;
                    self.pending_close = false;
                    self.engine.cancelOwner(.http1);
                    self.closeConn(bus, idx);
                    return;
                }
                // If an inline body was buffered while headers were in flight, flush it now.
                if (self.queued_body_len > 0) {
                    const len = self.queued_body_len;
                    self.queued_body_len = 0;
                    self.tx_in_flight = ipc.send(&bus.router, .{
                        .source = ipc.Program.http,
                        .target = ipc.Program.tcp,
                        .kind = ipc.Kind.tcp_send,
                        .connection_id = self.active_id,
                        .request_id = self.active_id,
                        .block_id = tx_body_block,
                        .offset = 0,
                        .length = len,
                    });
                    if (!self.tx_in_flight) {
                        self.pending_close = false;
                        self.closeConn(bus, idx);
                    }
                    return;
                }
                if (self.pending_close) {
                    self.pending_close = false;
                    self.closeConn(bus, idx);
                }
            },
            ipc.Kind.tcp_peer_closed => {
                if (c.state == .receiving) self.closeConn(bus, idx);
            },
            ipc.Kind.tcp_closed => {
                if (self.active_id == c.id) {
                    self.tx_in_flight = false;
                    self.queued_body_len = 0;
                    self.pending_close = false;
                    self.engine.cancelOwner(.http1);
                }
                c.* = .{};
            },
            else => {},
        }
    }

    fn dispatchConn(self: *Server, bus: *net.NetworkBus, idx: usize) void {
        const c = &self.conns[idx];
        var hdrs: [max_http_headers]wt.http1_parser.Header = undefined;
        const parsed = (wt.http1_parser.parseRequest(c.req[0..c.req_len], &hdrs, .{ .max_head = max_req_buf, .max_headers = max_http_headers }) catch {
            self.closeConn(bus, idx);
            return;
        }) orelse {
            self.closeConn(bus, idx);
            return;
        };
        const body = if (c.req_len > parsed.len)
            c.req[parsed.len..@min(c.req_len, parsed.len + c.content_length)]
        else
            &.{};

        self.active_idx = idx;
        self.active_id = c.id;
        self.header_len = 0;
        self.tx_in_flight = false;
        self.queued_body_len = 0;
        self.pending_close = false;

        var sctx: TcpSinkCtx = .{ .server = self, .bus = bus };
        _ = self.engine.start(.http1, .{
            .method = parsed.head.method,
            .target = parsed.head.target,
            .body = body,
        }, makeSink(&sctx));
    }
};

fn makeSink(ctx: *TcpSinkCtx) app.Sink {
    return .{
        .ctx = ctx,
        .can_write = sinkCanWrite,
        .send_headers = sinkSendHeaders,
        .send_chunk = sinkSendChunk,
        .finish = sinkFinish,
        .abort = sinkAbort,
    };
}

fn sinkCanWrite(raw: *anyopaque) bool {
    const ctx: *TcpSinkCtx = @ptrCast(@alignCast(raw));
    return !ctx.server.tx_in_flight;
}

fn statusReason(code: u16) []const u8 {
    return switch (code) {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        404 => "Not Found",
        503 => "Service Unavailable",
        else => "Internal Server Error",
    };
}

fn sinkSendHeaders(raw: *anyopaque, head: app.ResponseHead) bool {
    const ctx: *TcpSinkCtx = @ptrCast(@alignCast(raw));
    const s = ctx.server;
    const hdr = if (head.content_disposition) |disp|
        std.fmt.bufPrint(&tx_hdr_buf, "HTTP/1.1 {d} {s}\r\nContent-Type: {s}\r\nContent-Disposition: {s}\r\nContent-Length: {d}\r\nServer: detonation-wt\r\nConnection: close\r\n\r\n", .{
            head.status_code, statusReason(head.status_code), head.content_type, disp, head.content_length,
        }) catch return false
    else
        std.fmt.bufPrint(&tx_hdr_buf, "HTTP/1.1 {d} {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nServer: detonation-wt\r\nConnection: close\r\n\r\n", .{
            head.status_code, statusReason(head.status_code), head.content_type, head.content_length,
        }) catch return false;

    // Stage the header until the first chunk so a small response needs
    // only one TCP SEND. HEAD and empty responses flush in sinkFinish.
    s.header_len = hdr.len;
    return true;
}

fn flushHeader(ctx: *TcpSinkCtx) bool {
    const s = ctx.server;
    s.tx_in_flight = ipc.send(&ctx.bus.router, .{
        .source = ipc.Program.http,
        .target = ipc.Program.tcp,
        .kind = ipc.Kind.tcp_send,
        .connection_id = s.active_id,
        .request_id = s.active_id,
        .block_id = tx_hdr_block,
        .offset = 0,
        .length = @intCast(s.header_len),
    });
    s.header_len = 0;
    if (!s.tx_in_flight) s.closeConn(ctx.bus, s.active_idx);
    return s.tx_in_flight;
}

fn sinkSendChunk(raw: *anyopaque, data: []const u8) bool {
    const ctx: *TcpSinkCtx = @ptrCast(@alignCast(raw));
    const s = ctx.server;
    if (data.len == 0) return true;
    if (data.len > tx_body_buf.len) return false;
    if (s.header_len + data.len > tx_body_buf.len and !flushHeader(ctx)) return false;
    const prefix = s.header_len;
    @memcpy(tx_body_buf[0..prefix], tx_hdr_buf[0..prefix]);
    @memcpy(tx_body_buf[prefix..][0..data.len], data);
    s.header_len = 0;
    // If headers are still in flight (inline response), queue body for immediate send on hdr completion.
    if (s.tx_in_flight) {
        s.queued_body_len = @intCast(data.len);
        return true;
    }
    s.tx_in_flight = ipc.send(&ctx.bus.router, .{
        .source = ipc.Program.http,
        .target = ipc.Program.tcp,
        .kind = ipc.Kind.tcp_send,
        .connection_id = s.active_id,
        .request_id = s.active_id,
        .block_id = tx_body_block,
        .offset = 0,
        .length = @intCast(prefix + data.len),
    });
    if (!s.tx_in_flight) s.closeConn(ctx.bus, s.active_idx);
    return s.tx_in_flight;
}

fn sinkFinish(raw: *anyopaque) void {
    const ctx: *TcpSinkCtx = @ptrCast(@alignCast(raw));
    const s = ctx.server;
    if (s.header_len != 0 and !flushHeader(ctx)) return;
    if (s.tx_in_flight or s.queued_body_len > 0) {
        s.pending_close = true;
    } else {
        s.closeConn(ctx.bus, s.active_idx);
    }
}

fn sinkAbort(raw: *anyopaque) void {
    const ctx: *TcpSinkCtx = @ptrCast(@alignCast(raw));
    const s = ctx.server;
    s.tx_in_flight = false;
    s.queued_body_len = 0;
    s.pending_close = false;
    s.closeConn(ctx.bus, s.active_idx);
}
