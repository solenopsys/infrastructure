//! Native HTTP/1.1 gateway over Revolution's bare-metal TCP stack (`tcp_stack.zig`).
//! Runs inside the Detonation guest alongside `h3_gateway.zig`, sharing the exact same
//! internal Config, Mosaic BuddyBlocks, LZ4 decompression, and zRun callbacks so any
//! standard browser (Firefox, Chrome, Safari) can open the VM directly with zero flags.
const std = @import("std");
const net = @import("net_abi");
const ipc = @import("ipc_abi");
const lz4 = @import("lz4_routine.zig");
const h3 = @import("h3_gateway.zig");
const storage = @import("revolution-abi").storage;

const max_req_buf = 8 * storage.kib;
const max_blocks_per_blob = 64;
const tx_hdr_block: ipc.BlockId = 0x2000;
const tx_body_block: ipc.BlockId = 0x2001;

// Static BSS buffers (shared with bare-metal single-threaded reactor, never on stack).
var tx_hdr_buf: [4096]u8 align(16) = undefined;
var tx_body_buf: [net.max_send_size]u8 align(16) = undefined;
var block_buf: [storage.max_block_size]u8 = undefined;
var json_buf: [64 * storage.kib]u8 = undefined;
var arg_buf: [8 * storage.kib]u8 = undefined;

const ConnState = enum { free, receiving, queued, active, closing };

const Conn = struct {
    id: u32 = 0,
    state: ConnState = .free,
    req_len: usize = 0,
    req: [max_req_buf]u8 = undefined,
    header_end: usize = 0,
    content_length: usize = 0,
    peer_closed: bool = false,
};

const PendingPhase = enum {
    idle,
    script_wait,
    pdf_manifest_wait,
    pdf_meta_block_wait,
    sending_hdr,
    fetching_block,
    sending_body,
};

const Pending = struct {
    phase: PendingPhase = .idle,
    conn_idx: usize = 0,
    conn_id: u32 = 0,
    call_id: u64 = 0,
    // Script params
    service: [64]u8 = undefined,
    service_len: usize = 0,
    method: [64]u8 = undefined,
    method_len: usize = 0,
    args_len: usize = 0,
    // Response streaming
    hdr_len: u32 = 0,
    body_len: u32 = 0,
    has_inline_body: bool = false,
    // Multi-block streaming (SPA or PDF)
    sha_hex: [64]u8 = undefined,
    meta_hash: [32]u8 = undefined,
    block_hashes: [max_blocks_per_blob][32]u8 = undefined,
    block_count: usize = 0,
    block_idx: usize = 0,
    codec_lz4: bool = true,
    raw_size: usize = 0,
    bytes_sent: usize = 0,
    is_head: bool = false,
};

pub const Server = struct {
    callbacks: h3.Callbacks,
    initialized: bool = false,
    listen_sent: bool = false,
    next_call_seq: u64 = 1,
    conns: [net.max_connections]Conn = @splat(.{}),
    pending: Pending = .{},

    fn nextCallId(self: *Server) u64 {
        const seq = self.next_call_seq;
        self.next_call_seq +%= 1;
        // Distinct high-bit tag (0x4000...) so call_ids never collide with NRPC or H3.
        return (@as(u64, 1) << 62) | seq;
    }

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

        if (self.pending.phase != .idle) {
            self.stepPending(bus);
        }

        if (self.pending.phase == .idle) {
            for (&self.conns, 0..) |*c, idx| {
                if (c.state == .queued) {
                    c.state = .active;
                    self.dispatch(bus, idx);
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
                        if (std.mem.indexOf(u8, c.req[0..c.req_len], "\r\n\r\n")) |pos| {
                            c.header_end = pos + 4;
                            c.content_length = parseContentLength(c.req[0..pos]);
                        }
                    }
                    if (c.header_end != 0 and c.req_len >= c.header_end + c.content_length) {
                        c.state = .queued;
                    } else if (c.req_len == c.req.len) {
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
                if (self.pending.phase == .idle or self.pending.conn_id != msg.connection_id) return;
                if (msg.status != 0) {
                    self.pending.phase = .idle;
                    self.closeConn(bus, idx);
                    return;
                }
                if (self.pending.phase == .sending_hdr) {
                    if (self.pending.is_head) {
                        self.pending.phase = .idle;
                        self.closeConn(bus, idx);
                    } else if (self.pending.has_inline_body and self.pending.body_len > 0) {
                        self.pending.phase = .sending_body;
                        self.sendBodyBlock(bus, self.pending.body_len);
                    } else if (self.pending.block_count > 0) {
                        self.pending.phase = .fetching_block;
                        self.stepPending(bus);
                    } else {
                        self.pending.phase = .idle;
                        self.closeConn(bus, idx);
                    }
                } else if (self.pending.phase == .sending_body) {
                    if (self.pending.has_inline_body or self.pending.block_idx >= self.pending.block_count) {
                        self.pending.phase = .idle;
                        self.closeConn(bus, idx);
                    } else {
                        self.pending.phase = .fetching_block;
                        self.stepPending(bus);
                    }
                }
            },
            ipc.Kind.tcp_peer_closed => {
                c.peer_closed = true;
                if (c.state == .receiving) self.closeConn(bus, idx);
            },
            ipc.Kind.tcp_closed => {
                if (self.pending.phase != .idle and self.pending.conn_id == c.id) {
                    self.pending.phase = .idle;
                }
                c.* = .{};
            },
            else => {},
        }
    }

    fn dispatch(self: *Server, bus: *net.NetworkBus, idx: usize) void {
        const c = &self.conns[idx];
        const req_bytes = c.req[0..c.req_len];
        const line_end = std.mem.indexOf(u8, req_bytes, "\r\n") orelse {
            self.startInlineError(bus, idx, "400 Bad Request", "bad_request");
            return;
        };
        const line = req_bytes[0..line_end];
        const sp1 = std.mem.indexOfScalar(u8, line, ' ') orelse {
            self.startInlineError(bus, idx, "400 Bad Request", "bad_request");
            return;
        };
        const sp2 = std.mem.indexOfScalarPos(u8, line, sp1 + 1, ' ') orelse {
            self.startInlineError(bus, idx, "400 Bad Request", "bad_request");
            return;
        };
        const method = line[0..sp1];
        const raw_target = line[sp1 + 1 .. sp2];
        const q_idx = std.mem.indexOfScalar(u8, raw_target, '?');
        const path = if (q_idx) |i| raw_target[0..i] else raw_target;
        const query = if (q_idx) |i| raw_target[i + 1 ..] else "";
        const is_head = std.mem.eql(u8, method, "HEAD");

        if (std.mem.eql(u8, method, "OPTIONS")) {
            self.startInline(bus, idx, "204 No Content", "text/plain", &.{}, false);
            return;
        }

        if (std.mem.eql(u8, path, "/hw")) {
            var hw_buf: [storage.min_block_size]u8 = undefined;
            const len = self.callbacks.hw(&hw_buf) catch {
                self.startInlineError(bus, idx, "503 Service Unavailable", "hw_unavailable");
                return;
            };
            self.startInline(bus, idx, "200 OK", "text/html; charset=utf-8", hw_buf[0..len], is_head);
            return;
        }

        if (std.mem.eql(u8, method, "GET") and std.mem.eql(u8, path, "/api/cluster")) {
            var w = std.Io.Writer.fixed(&json_buf);
            std.json.Stringify.value(.{
                .node = self.callbacks.node_number(),
                .nodes_online = self.callbacks.fresh_nodes(),
                .total_parts = @as(u32, 0),
            }, .{}, &w) catch {
                self.startInlineError(bus, idx, "500 Internal Server Error", "encode_error");
                return;
            };
            self.startInline(bus, idx, "200 OK", "application/json", w.buffered(), false);
            return;
        }

        if (std.mem.eql(u8, method, "GET") and std.mem.eql(u8, path, "/api/search")) {
            var q_dec: [256]u8 = undefined;
            var mode_dec: [32]u8 = undefined;
            const q_val = h3.urlDecodeQueryParam(query, "q", &q_dec) orelse "";
            const mode_val = h3.urlDecodeQueryParam(query, "mode", &mode_dec) orelse "prefix";
            var limit_buf: [16]u8 = undefined;
            var offset_buf: [16]u8 = undefined;
            const limit_str = h3.urlDecodeQueryParam(query, "limit", &limit_buf) orelse "30";
            const offset_str = h3.urlDecodeQueryParam(query, "offset", &offset_buf) orelse "0";
            const limit = std.fmt.parseInt(u32, limit_str, 10) catch 30;
            const offset = std.fmt.parseInt(u32, offset_str, 10) catch 0;

            var w = std.Io.Writer.fixed(&arg_buf);
            std.json.Stringify.value(.{ q_val, limit, offset, mode_val }, .{}, &w) catch {
                self.startInlineError(bus, idx, "400 Bad Request", "bad_query");
                return;
            };
            self.startScript(idx, "datasheets", "search", w.buffered().len, .script_wait);
            self.stepPending(bus);
            return;
        }

        if (std.mem.eql(u8, method, "GET") and std.mem.startsWith(u8, path, "/api/datasheet/") and std.mem.endsWith(u8, path, ".pdf")) {
            const sha = path["/api/datasheet/".len .. path.len - ".pdf".len];
            if (sha.len != 64 or !h3.isHex(sha)) {
                self.startInlineError(bus, idx, "400 Bad Request", "invalid_sha256");
                return;
            }
            var sha_lower: [64]u8 = undefined;
            for (sha, 0..) |ch, i| sha_lower[i] = std.ascii.toLower(ch);
            var w = std.Io.Writer.fixed(&arg_buf);
            std.json.Stringify.value(.{sha_lower[0..]}, .{}, &w) catch {
                self.startInlineError(bus, idx, "500 Internal Server Error", "encode_error");
                return;
            };
            self.startScript(idx, "datasheets", "manifest", w.buffered().len, .pdf_manifest_wait);
            self.pending.sha_hex = sha_lower;
            self.stepPending(bus);
            return;
        }

        if (std.mem.eql(u8, method, "POST") and std.mem.startsWith(u8, path, "/api/rpc/")) {
            const rest = path["/api/rpc/".len..];
            if (std.mem.indexOfScalar(u8, rest, '/')) |slash| {
                const svc = rest[0..slash];
                const meth = rest[slash + 1 ..];
                if (svc.len > 0 and svc.len <= 64 and meth.len > 0 and meth.len <= 64) {
                    const body = if (c.header_end > 0 and c.req_len > c.header_end)
                        c.req[c.header_end..@min(c.req_len, c.header_end + c.content_length)]
                    else
                        "[]";
                    if (body.len <= arg_buf.len) {
                        @memcpy(arg_buf[0..body.len], body);
                        self.startScript(idx, svc, meth, body.len, .script_wait);
                        self.stepPending(bus);
                        return;
                    }
                }
            }
            self.startInlineError(bus, idx, "400 Bad Request", "invalid_rpc_path");
            return;
        }

        if (std.mem.eql(u8, method, "GET") or is_head) {
            if (self.startSpaAsset(bus, idx, path, is_head)) return;
            if (std.mem.eql(u8, path, "/")) {
                var hw_buf: [storage.min_block_size]u8 = undefined;
                if (self.callbacks.hw(&hw_buf)) |len| {
                    self.startInline(bus, idx, "200 OK", "text/html; charset=utf-8", hw_buf[0..len], is_head);
                    return;
                } else |_| {}
            }
        }

        self.startInlineError(bus, idx, "404 Not Found", "not_found");
    }

    fn startScript(self: *Server, idx: usize, service: []const u8, method: []const u8, args_len: usize, phase: PendingPhase) void {
        self.pending = .{
            .phase = phase,
            .conn_idx = idx,
            .conn_id = self.conns[idx].id,
            .call_id = self.nextCallId(),
            .service_len = service.len,
            .method_len = method.len,
            .args_len = args_len,
        };
        @memcpy(self.pending.service[0..service.len], service);
        @memcpy(self.pending.method[0..method.len], method);
    }

    fn resolveDefaultApp(self: *Server, buf: *[64]u8) []const u8 {
        var tmp: [128]u8 = undefined;
        var w = std.Io.Writer.fixed(&tmp);
        if (self.callbacks.read_setting("/http/default_app", &w) catch false) {
            const raw = w.buffered();
            if (raw.len >= 2 and raw[0] == '"' and raw[raw.len - 1] == '"') {
                const inner = raw[1 .. raw.len - 1];
                if (inner.len > 0 and inner.len <= buf.len) {
                    @memcpy(buf[0..inner.len], inner);
                    return buf[0..inner.len];
                }
            }
        }
        return "datasheets";
    }

    fn startSpaAsset(self: *Server, bus: *net.NetworkBus, idx: usize, path: []const u8, is_head: bool) bool {
        var app_buf: [64]u8 = undefined;
        const app = self.resolveDefaultApp(&app_buf);
        var ptr_buf: [128]u8 = undefined;
        const ptr = std.fmt.bufPrint(&ptr_buf, "/apps/{s}/spa", .{app}) catch return false;

        var w = std.Io.Writer.fixed(&json_buf);
        const found = self.callbacks.read_setting(ptr, &w) catch return false;
        if (!found) return false;

        var arena_buf: [32 * storage.kib]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), w.buffered(), .{}) catch return false;
        if (parsed != .object) return false;

        const key = h3.mapSpaKey(path);
        const entry_val = parsed.object.get(key) orelse
            (if (path.len > 1 and path[0] == '/') parsed.object.get(path[1..]) else null) orelse
            parsed.object.get(path) orelse return false;
        if (entry_val != .object) return false;

        const mime_val = entry_val.object.get("mime") orelse return false;
        const raw_size_val = entry_val.object.get("raw_size") orelse return false;
        const blocks_val = entry_val.object.get("blocks") orelse return false;
        if (mime_val != .string or raw_size_val != .integer or blocks_val != .array) return false;
        const block_items = blocks_val.array.items;
        if (block_items.len == 0 or block_items.len > max_blocks_per_blob) return false;

        var is_lz4 = true;
        if (entry_val.object.get("codec")) |cv| {
            if (cv == .string) is_lz4 = std.mem.eql(u8, cv.string, "lz4");
        }

        self.pending = .{
            .phase = .sending_hdr,
            .conn_idx = idx,
            .conn_id = self.conns[idx].id,
            .call_id = self.nextCallId(),
            .block_count = block_items.len,
            .block_idx = 0,
            .codec_lz4 = is_lz4,
            .raw_size = @intCast(raw_size_val.integer),
            .bytes_sent = 0,
            .is_head = is_head,
        };
        for (block_items, 0..) |b, i| {
            if (b != .string or b.string.len != 64) {
                self.pending.phase = .idle;
                return false;
            }
            _ = std.fmt.hexToBytes(&self.pending.block_hashes[i], b.string) catch {
                self.pending.phase = .idle;
                return false;
            };
        }

        const hdr = std.fmt.bufPrint(&tx_hdr_buf, "HTTP/1.1 200 OK\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nServer: detonation-wt\r\nConnection: close\r\n\r\n", .{
            mime_val.string, self.pending.raw_size,
        }) catch {
            self.pending.phase = .idle;
            return false;
        };
        self.pending.hdr_len = @intCast(hdr.len);
        self.sendHdrBlock(bus);
        return true;
    }

    fn startInline(self: *Server, bus: *net.NetworkBus, idx: usize, status: []const u8, content_type: []const u8, body: []const u8, is_head: bool) void {
        if (body.len > tx_body_buf.len) {
            self.startInlineError(bus, idx, "500 Internal Server Error", "response_too_large");
            return;
        }
        const hdr = std.fmt.bufPrint(&tx_hdr_buf, "HTTP/1.1 {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nServer: detonation-wt\r\nConnection: close\r\n\r\n", .{
            status, content_type, body.len,
        }) catch {
            self.closeConn(bus, idx);
            return;
        };
        if (body.len > 0 and !is_head) @memcpy(tx_body_buf[0..body.len], body);
        self.pending = .{
            .phase = .sending_hdr,
            .conn_idx = idx,
            .conn_id = self.conns[idx].id,
            .hdr_len = @intCast(hdr.len),
            .body_len = @intCast(body.len),
            .has_inline_body = true,
            .is_head = is_head,
        };
        self.sendHdrBlock(bus);
    }

    fn startInlineError(self: *Server, bus: *net.NetworkBus, idx: usize, status: []const u8, code: []const u8) void {
        var buf: [256]u8 = undefined;
        var w = std.Io.Writer.fixed(&buf);
        std.json.Stringify.value(.{ .@"error" = code }, .{}, &w) catch {
            self.closeConn(bus, idx);
            return;
        };
        self.startInline(bus, idx, status, "application/json", w.buffered(), false);
    }

    fn sendHdrBlock(self: *Server, bus: *net.NetworkBus) void {
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.http,
            .target = ipc.Program.tcp,
            .kind = ipc.Kind.tcp_send,
            .connection_id = self.pending.conn_id,
            .request_id = self.pending.conn_id,
            .block_id = tx_hdr_block,
            .offset = 0,
            .length = self.pending.hdr_len,
        })) {
            const idx = self.pending.conn_idx;
            self.pending.phase = .idle;
            self.closeConn(bus, idx);
        }
    }

    fn sendBodyBlock(self: *Server, bus: *net.NetworkBus, len: u32) void {
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.http,
            .target = ipc.Program.tcp,
            .kind = ipc.Kind.tcp_send,
            .connection_id = self.pending.conn_id,
            .request_id = self.pending.conn_id,
            .block_id = tx_body_block,
            .offset = 0,
            .length = len,
        })) {
            const idx = self.pending.conn_idx;
            self.pending.phase = .idle;
            self.closeConn(bus, idx);
        }
    }

    fn stepPending(self: *Server, bus: *net.NetworkBus) void {
        switch (self.pending.phase) {
            .idle, .sending_hdr, .sending_body => return,
            .script_wait => {
                var w = std.Io.Writer.fixed(&json_buf);
                const result = self.callbacks.script(
                    self.pending.call_id,
                    self.pending.service[0..self.pending.service_len],
                    self.pending.method[0..self.pending.method_len],
                    arg_buf[0..self.pending.args_len],
                    &w,
                ) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "script_error");
                    return;
                } orelse return;
                if (result.len != 0) {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", result);
                } else {
                    self.startInline(bus, self.pending.conn_idx, "200 OK", "application/json", w.buffered(), false);
                }
            },
            .pdf_manifest_wait => {
                var w = std.Io.Writer.fixed(&json_buf);
                const result = self.callbacks.script(
                    self.pending.call_id,
                    self.pending.service[0..self.pending.service_len],
                    self.pending.method[0..self.pending.method_len],
                    arg_buf[0..self.pending.args_len],
                    &w,
                ) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "manifest_error");
                    return;
                } orelse return;
                if (result.len != 0) {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", result);
                    return;
                }
                var arena_buf: [8 * storage.kib]u8 = undefined;
                var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
                const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), w.buffered(), .{}) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", "manifest_not_found");
                    return;
                };
                if (parsed != .object) {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", "manifest_not_found");
                    return;
                }
                const val = parsed.object.get("value") orelse {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", "manifest_not_found");
                    return;
                };
                if (val != .object) {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", "manifest_not_found");
                    return;
                }
                const meta_val = val.object.get("meta") orelse {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", "manifest_missing_meta");
                    return;
                };
                if (meta_val != .string or meta_val.string.len != 64) {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_meta_hash");
                    return;
                }
                _ = std.fmt.hexToBytes(&self.pending.meta_hash, meta_val.string) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_meta_hash");
                    return;
                };
                self.pending.call_id = self.nextCallId();
                self.pending.phase = .pdf_meta_block_wait;
                self.stepPending(bus);
            },
            .pdf_meta_block_wait => {
                var w = std.Io.Writer.fixed(&block_buf);
                const result = self.callbacks.mosaic(
                    self.pending.call_id,
                    "get_raw",
                    &self.pending.meta_hash,
                    &w,
                ) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "mosaic_error");
                    return;
                } orelse return;
                if (result.len != 0) {
                    self.startInlineError(bus, self.pending.conn_idx, "404 Not Found", result);
                    return;
                }
                const trimmed = std.mem.trimEnd(u8, w.buffered(), "\x00");
                var arena_buf: [32 * storage.kib]u8 = undefined;
                var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
                const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), trimmed, .{}) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_pdf_meta");
                    return;
                };
                if (parsed != .object) {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_pdf_meta");
                    return;
                }
                const raw_size_val = parsed.object.get("raw_size") orelse {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_pdf_meta");
                    return;
                };
                const blocks_val = parsed.object.get("blocks") orelse {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_pdf_meta");
                    return;
                };
                if (raw_size_val != .integer or blocks_val != .array or blocks_val.array.items.len == 0 or blocks_val.array.items.len > max_blocks_per_blob) {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_pdf_blocks");
                    return;
                }
                for (blocks_val.array.items, 0..) |b, i| {
                    if (b != .string or b.string.len != 64) {
                        self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_block_hash");
                        return;
                    }
                    _ = std.fmt.hexToBytes(&self.pending.block_hashes[i], b.string) catch {
                        self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "invalid_block_hash");
                        return;
                    };
                }
                self.pending.block_count = blocks_val.array.items.len;
                self.pending.block_idx = 0;
                self.pending.codec_lz4 = true;
                self.pending.raw_size = @intCast(raw_size_val.integer);
                self.pending.bytes_sent = 0;

                const hdr = std.fmt.bufPrint(&tx_hdr_buf, "HTTP/1.1 200 OK\r\nContent-Type: application/pdf\r\nContent-Disposition: inline; filename=\"{s}.pdf\"\r\nContent-Length: {d}\r\nServer: detonation-wt\r\nConnection: close\r\n\r\n", .{
                    self.pending.sha_hex[0..], self.pending.raw_size,
                }) catch {
                    self.startInlineError(bus, self.pending.conn_idx, "500 Internal Server Error", "header_error");
                    return;
                };
                self.pending.hdr_len = @intCast(hdr.len);
                self.pending.call_id = self.nextCallId();
                self.pending.phase = .sending_hdr;
                self.sendHdrBlock(bus);
            },
            .fetching_block => {
                if (self.pending.block_idx >= self.pending.block_count) {
                    const idx = self.pending.conn_idx;
                    self.pending.phase = .idle;
                    self.closeConn(bus, idx);
                    return;
                }
                var w = std.Io.Writer.fixed(&block_buf);
                const result = self.callbacks.mosaic(
                    self.pending.call_id,
                    "get_raw",
                    &self.pending.block_hashes[self.pending.block_idx],
                    &w,
                ) catch {
                    const idx = self.pending.conn_idx;
                    self.pending.phase = .idle;
                    self.closeConn(bus, idx);
                    return;
                } orelse return;
                if (result.len != 0) {
                    const idx = self.pending.conn_idx;
                    self.pending.phase = .idle;
                    self.closeConn(bus, idx);
                    return;
                }
                const raw_block = w.buffered();
                const out_len: usize = if (self.pending.codec_lz4) blk: {
                    if (raw_block.len < 8) {
                        const idx = self.pending.conn_idx;
                        self.pending.phase = .idle;
                        self.closeConn(bus, idx);
                        return;
                    }
                    const comp_len = std.mem.readInt(u32, raw_block[0..4], .little);
                    const orig_len = std.mem.readInt(u32, raw_block[4..8], .little);
                    if (8 + comp_len > raw_block.len or orig_len > tx_body_buf.len) {
                        const idx = self.pending.conn_idx;
                        self.pending.phase = .idle;
                        self.closeConn(bus, idx);
                        return;
                    }
                    break :blk lz4.decompressBlock(raw_block[8..][0..comp_len], tx_body_buf[0..orig_len]) catch {
                        const idx = self.pending.conn_idx;
                        self.pending.phase = .idle;
                        self.closeConn(bus, idx);
                        return;
                    };
                } else blk: {
                    const rem = self.pending.raw_size -| self.pending.bytes_sent;
                    const take = @min(raw_block.len, @min(rem, tx_body_buf.len));
                    @memcpy(tx_body_buf[0..take], raw_block[0..take]);
                    break :blk take;
                };

                self.pending.bytes_sent += out_len;
                self.pending.block_idx += 1;
                self.pending.call_id = self.nextCallId();
                self.pending.phase = .sending_body;
                self.sendBodyBlock(bus, @intCast(out_len));
            },
        }
    }
};

fn parseContentLength(headers: []const u8) usize {
    var lines = std.mem.splitScalar(u8, headers, '\n');
    _ = lines.next();
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const name = std.mem.trim(u8, line[0..colon], " \t");
        if (!std.ascii.eqlIgnoreCase(name, "content-length")) continue;
        const val = std.mem.trim(u8, line[colon + 1 ..], " \t");
        return std.fmt.parseInt(usize, val, 10) catch 0;
    }
    return 0;
}
