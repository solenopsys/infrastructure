//! Native HTTP/3 gateway over WT QUIC inside the Detonation guest.
//! Serves static SPAs from Config + Mosaic BuddyBlocks (with LZ4 decompression),
//! built-in /hw, cluster status, and zRun TypeScript services directly from the VM.
const std = @import("std");
const wt = @import("wt-core");
const lz4 = @import("lz4_routine.zig");
const storage = @import("revolution-abi").storage;

const H3Connection = wt.h3_connection.H3Connection;
const Header = wt.h3_qpack.Header;
const ConnEntry = wt.connection_manager.ConnEntry;

pub const alpn_h3 = "h3";

const max_path_len = 512;
const max_method_len = 8;
const max_queued_requests = 16;
const max_blocks_per_blob = 64;
const max_stream_buffer_bytes = 512 * storage.kib;

// Static BSS buffers so large BuddyBlocks and JSON never touch the boot stack.
var shared_qpack_scratch: [wt.h3_qpack.SCRATCH_SIZE]u8 = undefined;
var block_buf: [storage.max_block_size]u8 = undefined;
var decomp_buf: [storage.max_block_size]u8 = undefined;
var json_buf: [64 * storage.kib]u8 = undefined;
var arg_buf: [8 * storage.kib]u8 = undefined;
var req_body_buf: [64 * storage.kib]u8 = undefined;
var req_body_len: usize = 0;

pub const Callbacks = struct {
    read_setting: *const fn (pointer: []const u8, writer: *std.Io.Writer) anyerror!bool,
    mosaic: *const fn (call_id: u64, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8,
    script: *const fn (call_id: u64, service: []const u8, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8,
    hw: *const fn (buf: *[storage.min_block_size]u8) anyerror!usize,
    node_number: *const fn () u8,
    fresh_nodes: *const fn () u8,
};

const QueuedRequest = struct {
    entry_id: u64 = 0,
    stream_id: u64 = 0,
    method: [max_method_len]u8 = undefined,
    method_len: usize = 0,
    path: [max_path_len]u8 = undefined,
    path_len: usize = 0,
    has_body: bool = false,
};

const StreamSlot = struct {
    active: bool = false,
    entry_id: u64 = 0,
    stream_id: u64 = 0,
    method: [max_method_len]u8 = undefined,
    method_len: usize = 0,
    path: [max_path_len]u8 = undefined,
    path_len: usize = 0,
    has_body: bool = false,
};

const PendingPhase = enum {
    idle,
    script_wait,
    pdf_manifest_wait,
    pdf_meta_block_wait,
    streaming_blocks,
};

const Pending = struct {
    phase: PendingPhase = .idle,
    entry_id: u64 = 0,
    stream_id: u64 = 0,
    call_id: u64 = 0,
    // Script call parameters
    service: [64]u8 = undefined,
    service_len: usize = 0,
    method: [64]u8 = undefined,
    method_len: usize = 0,
    args_len: usize = 0,
    // PDF / blob streaming state
    sha_hex: [64]u8 = undefined,
    meta_hash: [32]u8 = undefined,
    block_hashes: [max_blocks_per_blob][32]u8 = undefined,
    block_count: usize = 0,
    block_idx: usize = 0,
    codec_lz4: bool = true,
    raw_size: usize = 0,
    bytes_sent: usize = 0,
};

pub const Server = struct {
    callbacks: Callbacks,
    next_call_seq: u64 = 1,
    slots: [max_queued_requests]StreamSlot = @splat(.{}),
    queue: [max_queued_requests]QueuedRequest = undefined,
    q_head: usize = 0,
    q_count: usize = 0,
    pending: Pending = .{},

    fn nextCallId(self: *Server) u64 {
        const seq = self.next_call_seq;
        self.next_call_seq +%= 1;
        return (@as(u64, 1) << 63) | seq;
    }

    pub fn ensureInit(entry: *ConnEntry) !void {
        if (entry.h3_conn != null) return;
        if (!entry.conn.isEstablished()) return;
        if (!std.mem.eql(u8, entry.conn.negotiatedAlpn(), alpn_h3)) return;
        const alloc = entry.conn.allocator;
        const h3c = try alloc.create(H3Connection);
        h3c.* = H3Connection.init(alloc, entry.conn, true);
        h3c.qpack_scratch = &shared_qpack_scratch;
        h3c.initConnection() catch |err| {
            h3c.deinit();
            alloc.destroy(h3c);
            return err;
        };
        entry.h3_conn = h3c;
        entry.h3_initialized = true;
    }

    pub fn poll(self: *Server, entries: []*ConnEntry) void {
        // 1. Initialize H3 on newly established h3 connections and drain incoming H3 events.
        for (entries) |entry| {
            if (entry.conn.isClosed() or !entry.conn.isEstablished()) continue;
            if (!std.mem.eql(u8, entry.conn.negotiatedAlpn(), alpn_h3)) continue;
            ensureInit(entry) catch continue;
            const h3c = entry.h3_conn orelse continue;
            self.pollConnection(entry.id, h3c);
        }

        // 2. If active pending request belongs to a closed/gone connection, cancel it.
        if (self.pending.phase != .idle) {
            if (findH3(entries, self.pending.entry_id) == null) {
                self.pending.phase = .idle;
            }
        }

        // 3. Advance active async request, or start the next queued request.
        if (self.pending.phase != .idle) {
            if (findH3(entries, self.pending.entry_id)) |h3c| {
                self.stepPending(h3c);
            }
        }

        while (self.pending.phase == .idle and self.q_count > 0) {
            const req = self.queue[self.q_head];
            self.q_head = (self.q_head + 1) % max_queued_requests;
            self.q_count -= 1;
            const h3c = findH3(entries, req.entry_id) orelse continue;
            self.dispatch(req, h3c);
        }
    }

    fn findH3(entries: []*ConnEntry, entry_id: u64) ?*H3Connection {
        for (entries) |entry| {
            if (entry.id == entry_id and !entry.conn.isClosed()) return entry.h3_conn;
        }
        return null;
    }

    fn findSlot(self: *Server, entry_id: u64, stream_id: u64) ?*StreamSlot {
        for (&self.slots) |*s| {
            if (s.active and s.entry_id == entry_id and s.stream_id == stream_id) return s;
        }
        return null;
    }

    fn allocSlot(self: *Server, entry_id: u64, stream_id: u64) ?*StreamSlot {
        if (self.findSlot(entry_id, stream_id)) |s| return s;
        for (&self.slots) |*s| {
            if (!s.active) {
                s.* = .{ .active = true, .entry_id = entry_id, .stream_id = stream_id };
                return s;
            }
        }
        return null;
    }

    fn pollConnection(self: *Server, entry_id: u64, h3c: *H3Connection) void {
        var budget: usize = 32;
        while (budget > 0) : (budget -= 1) {
            const event = h3c.poll() catch return orelse break;
            switch (event) {
                .headers => |ev| {
                    var method: []const u8 = "GET";
                    var path: []const u8 = "/";
                    for (ev.headers) |h| {
                        if (std.mem.eql(u8, h.name, ":method")) method = h.value;
                        if (std.mem.eql(u8, h.name, ":path")) path = h.value;
                    }
                    if (self.allocSlot(entry_id, ev.stream_id)) |slot| {
                        slot.method_len = @min(method.len, max_method_len);
                        @memcpy(slot.method[0..slot.method_len], method[0..slot.method_len]);
                        slot.path_len = @min(path.len, max_path_len);
                        @memcpy(slot.path[0..slot.path_len], path[0..slot.path_len]);
                        slot.has_body = false;
                        req_body_len = 0;
                    } else {
                        sendError(h3c, ev.stream_id, "503", "busy");
                    }
                },
                .data => |ev| {
                    var tmp: [4096]u8 = undefined;
                    while (true) {
                        const n = h3c.recvBody(&tmp);
                        if (n == 0) break;
                        if (self.findSlot(entry_id, ev.stream_id)) |slot| {
                            slot.has_body = true;
                            const avail = req_body_buf.len - req_body_len;
                            const take = @min(n, avail);
                            if (take > 0) {
                                @memcpy(req_body_buf[req_body_len..][0..take], tmp[0..take]);
                                req_body_len += take;
                            }
                        }
                    }
                },
                .finished => |stream_id| {
                    if (self.findSlot(entry_id, stream_id)) |slot| {
                        const item = QueuedRequest{
                            .entry_id = entry_id,
                            .stream_id = stream_id,
                            .method = slot.method,
                            .method_len = slot.method_len,
                            .path = slot.path,
                            .path_len = slot.path_len,
                            .has_body = slot.has_body,
                        };
                        slot.active = false;
                        if (self.q_count < max_queued_requests) {
                            self.queue[(self.q_head + self.q_count) % max_queued_requests] = item;
                            self.q_count += 1;
                        } else {
                            sendError(h3c, stream_id, "503", "queue_full");
                        }
                    }
                },
                .request_cancelled => |ev| {
                    if (self.findSlot(entry_id, ev.stream_id)) |slot| slot.active = false;
                    if (self.pending.phase != .idle and self.pending.entry_id == entry_id and self.pending.stream_id == ev.stream_id) {
                        self.pending.phase = .idle;
                    }
                },
                else => {},
            }
        }
        h3c.drainDisposalQueue();
    }

    fn dispatch(self: *Server, req: QueuedRequest, h3c: *H3Connection) void {
        const method = req.method[0..req.method_len];
        const raw_target = req.path[0..req.path_len];
        const q_idx = std.mem.indexOfScalar(u8, raw_target, '?');
        const path = if (q_idx) |i| raw_target[0..i] else raw_target;
        const query = if (q_idx) |i| raw_target[i + 1 ..] else "";

        if (std.mem.eql(u8, method, "OPTIONS")) {
            const headers = [_]Header{
                .{ .name = ":status", .value = "204" },
                .{ .name = "server", .value = "detonation-wt" },
            };
            h3c.sendResponse(req.stream_id, &headers, null) catch {};
            return;
        }

        // 1. Built-in /hw page
        if (std.mem.eql(u8, path, "/hw")) {
            var hw_buf: [storage.min_block_size]u8 = undefined;
            const len = self.callbacks.hw(&hw_buf) catch {
                sendError(h3c, req.stream_id, "503", "hw_unavailable");
                return;
            };
            sendBytes(h3c, req.stream_id, "200", "text/html; charset=utf-8", hw_buf[0..len]);
            return;
        }

        // 2. Cluster status JSON: GET /api/cluster
        if (std.mem.eql(u8, method, "GET") and std.mem.eql(u8, path, "/api/cluster")) {
            var w = std.Io.Writer.fixed(&json_buf);
            std.json.Stringify.value(.{
                .node = self.callbacks.node_number(),
                .nodes_online = self.callbacks.fresh_nodes(),
                .total_parts = @as(u32, 0),
            }, .{}, &w) catch {
                sendError(h3c, req.stream_id, "500", "encode_error");
                return;
            };
            sendBytes(h3c, req.stream_id, "200", "application/json", w.buffered());
            return;
        }

        // 3. Datasheets search API: GET /api/search?q=&mode=&limit=&offset=
        if (std.mem.eql(u8, method, "GET") and std.mem.eql(u8, path, "/api/search")) {
            var q_dec: [256]u8 = undefined;
            var mode_dec: [32]u8 = undefined;
            const q_val = urlDecodeQueryParam(query, "q", &q_dec) orelse "";
            const mode_val = urlDecodeQueryParam(query, "mode", &mode_dec) orelse "prefix";
            var limit_buf: [16]u8 = undefined;
            var offset_buf: [16]u8 = undefined;
            const limit_str = urlDecodeQueryParam(query, "limit", &limit_buf) orelse "30";
            const offset_str = urlDecodeQueryParam(query, "offset", &offset_buf) orelse "0";
            const limit = std.fmt.parseInt(u32, limit_str, 10) catch 30;
            const offset = std.fmt.parseInt(u32, offset_str, 10) catch 0;

            var w = std.Io.Writer.fixed(&arg_buf);
            std.json.Stringify.value(.{ q_val, limit, offset, mode_val }, .{}, &w) catch {
                sendError(h3c, req.stream_id, "400", "bad_query");
                return;
            };
            self.startScript(req.entry_id, req.stream_id, "datasheets", "search", w.buffered().len, .script_wait);
            self.stepPending(h3c);
            return;
        }

        // 4. Datasheets PDF streaming: GET /api/datasheet/<sha256>.pdf
        if (std.mem.eql(u8, method, "GET") and std.mem.startsWith(u8, path, "/api/datasheet/") and std.mem.endsWith(u8, path, ".pdf")) {
            const sha = path["/api/datasheet/".len .. path.len - ".pdf".len];
            if (sha.len != 64 or !isHex(sha)) {
                sendError(h3c, req.stream_id, "400", "invalid_sha256");
                return;
            }
            var sha_lower: [64]u8 = undefined;
            for (sha, 0..) |c, i| sha_lower[i] = std.ascii.toLower(c);
            var w = std.Io.Writer.fixed(&arg_buf);
            std.json.Stringify.value(.{sha_lower[0..]}, .{}, &w) catch {
                sendError(h3c, req.stream_id, "500", "encode_error");
                return;
            };
            self.startScript(req.entry_id, req.stream_id, "datasheets", "manifest", w.buffered().len, .pdf_manifest_wait);
            self.pending.sha_hex = sha_lower;
            self.stepPending(h3c);
            return;
        }

        // 5. Generic zRun RPC over HTTP/3: POST /api/rpc/<service>/<method>
        if (std.mem.eql(u8, method, "POST") and std.mem.startsWith(u8, path, "/api/rpc/")) {
            const rest = path["/api/rpc/".len..];
            if (std.mem.indexOfScalar(u8, rest, '/')) |slash| {
                const svc = rest[0..slash];
                const meth = rest[slash + 1 ..];
                if (svc.len > 0 and svc.len <= 64 and meth.len > 0 and meth.len <= 64) {
                    const body = if (req.has_body and req_body_len > 0) req_body_buf[0..req_body_len] else "[]";
                    if (body.len <= arg_buf.len) {
                        @memcpy(arg_buf[0..body.len], body);
                        self.startScript(req.entry_id, req.stream_id, svc, meth, body.len, .script_wait);
                        self.stepPending(h3c);
                        return;
                    }
                }
            }
            sendError(h3c, req.stream_id, "400", "invalid_rpc_path");
            return;
        }

        // 6. Static SPA assets from replicated Config + Mosaic BuddyBlocks
        if (std.mem.eql(u8, method, "GET") or std.mem.eql(u8, method, "HEAD")) {
            if (self.startSpaAsset(req.entry_id, req.stream_id, path, h3c)) return;
            // Fallback for root "/" when no SPA is installed yet: serve built-in /hw
            if (std.mem.eql(u8, path, "/")) {
                var hw_buf: [storage.min_block_size]u8 = undefined;
                if (self.callbacks.hw(&hw_buf)) |len| {
                    sendBytes(h3c, req.stream_id, "200", "text/html; charset=utf-8", hw_buf[0..len]);
                    return;
                } else |_| {}
            }
        }

        sendError(h3c, req.stream_id, "404", "not_found");
    }

    fn startScript(self: *Server, entry_id: u64, stream_id: u64, service: []const u8, method: []const u8, args_len: usize, phase: PendingPhase) void {
        self.pending = .{
            .phase = phase,
            .entry_id = entry_id,
            .stream_id = stream_id,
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

    fn startSpaAsset(self: *Server, entry_id: u64, stream_id: u64, path: []const u8, h3c: *H3Connection) bool {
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

        const key = mapSpaKey(path);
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
        if (entry_val.object.get("codec")) |c| {
            if (c == .string) is_lz4 = std.mem.eql(u8, c.string, "lz4");
        }

        self.pending = .{
            .phase = .streaming_blocks,
            .entry_id = entry_id,
            .stream_id = stream_id,
            .call_id = self.nextCallId(),
            .block_count = block_items.len,
            .block_idx = 0,
            .codec_lz4 = is_lz4,
            .raw_size = @intCast(raw_size_val.integer),
            .bytes_sent = 0,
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

        var len_buf: [24]u8 = undefined;
        const len_str = std.fmt.bufPrint(&len_buf, "{d}", .{self.pending.raw_size}) catch "0";
        const headers = [_]Header{
            .{ .name = ":status", .value = "200" },
            .{ .name = "content-type", .value = mime_val.string },
            .{ .name = "content-length", .value = len_str },
            .{ .name = "server", .value = "detonation-wt" },
        };
        h3c.sendResponseHeaders(stream_id, &headers) catch {
            self.pending.phase = .idle;
            return true;
        };
        self.stepPending(h3c);
        return true;
    }

    fn stepPending(self: *Server, h3c: *H3Connection) void {
        switch (self.pending.phase) {
            .idle => return,
            .script_wait => {
                var w = std.Io.Writer.fixed(&json_buf);
                const result = self.callbacks.script(
                    self.pending.call_id,
                    self.pending.service[0..self.pending.service_len],
                    self.pending.method[0..self.pending.method_len],
                    arg_buf[0..self.pending.args_len],
                    &w,
                ) catch {
                    sendError(h3c, self.pending.stream_id, "500", "script_error");
                    self.pending.phase = .idle;
                    return;
                } orelse return; // still pending

                if (result.len != 0) {
                    sendError(h3c, self.pending.stream_id, "500", result);
                } else {
                    sendBytes(h3c, self.pending.stream_id, "200", "application/json", w.buffered());
                }
                self.pending.phase = .idle;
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
                    sendError(h3c, self.pending.stream_id, "500", "manifest_error");
                    self.pending.phase = .idle;
                    return;
                } orelse return;

                if (result.len != 0) {
                    sendError(h3c, self.pending.stream_id, "404", result);
                    self.pending.phase = .idle;
                    return;
                }
                var arena_buf: [8 * storage.kib]u8 = undefined;
                var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
                const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), w.buffered(), .{}) catch {
                    sendError(h3c, self.pending.stream_id, "404", "manifest_not_found");
                    self.pending.phase = .idle;
                    return;
                };
                if (parsed != .object) {
                    sendError(h3c, self.pending.stream_id, "404", "manifest_not_found");
                    self.pending.phase = .idle;
                    return;
                }
                const val = parsed.object.get("value") orelse {
                    sendError(h3c, self.pending.stream_id, "404", "manifest_not_found");
                    self.pending.phase = .idle;
                    return;
                };
                if (val != .object) {
                    sendError(h3c, self.pending.stream_id, "404", "manifest_not_found");
                    self.pending.phase = .idle;
                    return;
                }
                const meta_val = val.object.get("meta") orelse {
                    sendError(h3c, self.pending.stream_id, "404", "manifest_missing_meta");
                    self.pending.phase = .idle;
                    return;
                };
                if (meta_val != .string or meta_val.string.len != 64) {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_meta_hash");
                    self.pending.phase = .idle;
                    return;
                }
                _ = std.fmt.hexToBytes(&self.pending.meta_hash, meta_val.string) catch {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_meta_hash");
                    self.pending.phase = .idle;
                    return;
                };
                self.pending.call_id = self.nextCallId();
                self.pending.phase = .pdf_meta_block_wait;
                self.stepPending(h3c);
            },
            .pdf_meta_block_wait => {
                var w = std.Io.Writer.fixed(&block_buf);
                const result = self.callbacks.mosaic(
                    self.pending.call_id,
                    "get_raw",
                    &self.pending.meta_hash,
                    &w,
                ) catch {
                    sendError(h3c, self.pending.stream_id, "500", "mosaic_error");
                    self.pending.phase = .idle;
                    return;
                } orelse return;

                if (result.len != 0) {
                    sendError(h3c, self.pending.stream_id, "404", result);
                    self.pending.phase = .idle;
                    return;
                }
                const trimmed = std.mem.trimEnd(u8, w.buffered(), "\x00");
                var arena_buf: [32 * storage.kib]u8 = undefined;
                var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
                const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), trimmed, .{}) catch {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_pdf_meta");
                    self.pending.phase = .idle;
                    return;
                };
                if (parsed != .object) {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_pdf_meta");
                    self.pending.phase = .idle;
                    return;
                }
                const raw_size_val = parsed.object.get("raw_size") orelse {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_pdf_meta");
                    self.pending.phase = .idle;
                    return;
                };
                const blocks_val = parsed.object.get("blocks") orelse {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_pdf_meta");
                    self.pending.phase = .idle;
                    return;
                };
                if (raw_size_val != .integer or blocks_val != .array or blocks_val.array.items.len == 0 or blocks_val.array.items.len > max_blocks_per_blob) {
                    sendError(h3c, self.pending.stream_id, "500", "invalid_pdf_blocks");
                    self.pending.phase = .idle;
                    return;
                }
                for (blocks_val.array.items, 0..) |b, i| {
                    if (b != .string or b.string.len != 64) {
                        sendError(h3c, self.pending.stream_id, "500", "invalid_block_hash");
                        self.pending.phase = .idle;
                        return;
                    }
                    _ = std.fmt.hexToBytes(&self.pending.block_hashes[i], b.string) catch {
                        sendError(h3c, self.pending.stream_id, "500", "invalid_block_hash");
                        self.pending.phase = .idle;
                        return;
                    };
                }
                self.pending.block_count = blocks_val.array.items.len;
                self.pending.block_idx = 0;
                self.pending.codec_lz4 = true;
                self.pending.raw_size = @intCast(raw_size_val.integer);
                self.pending.bytes_sent = 0;

                var len_buf: [24]u8 = undefined;
                const len_str = std.fmt.bufPrint(&len_buf, "{d}", .{self.pending.raw_size}) catch "0";
                var disp_buf: [128]u8 = undefined;
                const disp = std.fmt.bufPrint(&disp_buf, "inline; filename=\"{s}.pdf\"", .{self.pending.sha_hex[0..]}) catch "inline";
                const headers = [_]Header{
                    .{ .name = ":status", .value = "200" },
                    .{ .name = "content-type", .value = "application/pdf" },
                    .{ .name = "content-disposition", .value = disp },
                    .{ .name = "content-length", .value = len_str },
                    .{ .name = "server", .value = "detonation-wt" },
                };
                h3c.sendResponseHeaders(self.pending.stream_id, &headers) catch {
                    self.pending.phase = .idle;
                    return;
                };
                self.pending.call_id = self.nextCallId();
                self.pending.phase = .streaming_blocks;
                self.stepPending(h3c);
            },
            .streaming_blocks => {
                while (self.pending.block_idx < self.pending.block_count) {
                    if (h3c.streamBufferedBytes(self.pending.stream_id)) |buffered| {
                        if (buffered >= max_stream_buffer_bytes) return;
                    }
                    var w = std.Io.Writer.fixed(&block_buf);
                    const result = self.callbacks.mosaic(
                        self.pending.call_id,
                        "get_raw",
                        &self.pending.block_hashes[self.pending.block_idx],
                        &w,
                    ) catch {
                        h3c.cancelRequest(self.pending.stream_id, @backingInt(wt.h3_connection.H3Error.internal_error));
                        self.pending.phase = .idle;
                        return;
                    } orelse return; // waiting for Mosaic

                    if (result.len != 0) {
                        h3c.cancelRequest(self.pending.stream_id, @backingInt(wt.h3_connection.H3Error.internal_error));
                        self.pending.phase = .idle;
                        return;
                    }

                    const raw_block = w.buffered();
                    const chunk: []const u8 = if (self.pending.codec_lz4) blk: {
                        if (raw_block.len < 8) {
                            h3c.cancelRequest(self.pending.stream_id, @backingInt(wt.h3_connection.H3Error.internal_error));
                            self.pending.phase = .idle;
                            return;
                        }
                        const comp_len = std.mem.readInt(u32, raw_block[0..4], .little);
                        const orig_len = std.mem.readInt(u32, raw_block[4..8], .little);
                        if (8 + comp_len > raw_block.len or orig_len > decomp_buf.len) {
                            h3c.cancelRequest(self.pending.stream_id, @backingInt(wt.h3_connection.H3Error.internal_error));
                            self.pending.phase = .idle;
                            return;
                        }
                        const written = lz4.decompressBlock(raw_block[8..][0..comp_len], decomp_buf[0..orig_len]) catch {
                            h3c.cancelRequest(self.pending.stream_id, @backingInt(wt.h3_connection.H3Error.internal_error));
                            self.pending.phase = .idle;
                            return;
                        };
                        break :blk decomp_buf[0..written];
                    } else blk: {
                        const rem = self.pending.raw_size -| self.pending.bytes_sent;
                        break :blk raw_block[0..@min(raw_block.len, rem)];
                    };

                    h3c.sendResponseData(self.pending.stream_id, chunk) catch {
                        self.pending.phase = .idle;
                        return;
                    };
                    self.pending.bytes_sent += chunk.len;
                    self.pending.block_idx += 1;
                    self.pending.call_id = self.nextCallId();
                }

                h3c.finishResponse(self.pending.stream_id, null) catch {};
                self.pending.phase = .idle;
            },
        }
    }
};

fn sendBytes(h3c: *H3Connection, stream_id: u64, status: []const u8, content_type: []const u8, body: []const u8) void {
    var len_buf: [24]u8 = undefined;
    const len_str = std.fmt.bufPrint(&len_buf, "{d}", .{body.len}) catch "0";
    const headers = [_]Header{
        .{ .name = ":status", .value = status },
        .{ .name = "content-type", .value = content_type },
        .{ .name = "content-length", .value = len_str },
        .{ .name = "server", .value = "detonation-wt" },
    };
    h3c.sendResponse(stream_id, &headers, body) catch {};
}

fn sendError(h3c: *H3Connection, stream_id: u64, status: []const u8, code: []const u8) void {
    var buf: [256]u8 = undefined;
    var w = std.Io.Writer.fixed(&buf);
    std.json.Stringify.value(.{ .@"error" = code }, .{}, &w) catch return;
    sendBytes(h3c, stream_id, status, "application/json", w.buffered());
}

pub fn mapSpaKey(path: []const u8) []const u8 {
    if (std.mem.eql(u8, path, "/") or std.mem.eql(u8, path, "/index.html")) return "index";
    if (std.mem.eql(u8, path, "/styles.css")) return "styles";
    if (std.mem.eql(u8, path, "/main.js")) return "main";
    if (std.mem.eql(u8, path, "/converged-core.wasm")) return "wasm";
    if (path.len > 1 and path[0] == '/') return path[1..];
    return path;
}

pub fn isHex(s: []const u8) bool {
    for (s) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

pub fn urlDecodeQueryParam(query: []const u8, name: []const u8, out: []u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, query, '&');
    while (it.next()) |pair| {
        if (pair.len == 0) continue;
        const eq = std.mem.indexOfScalar(u8, pair, '=');
        const k = if (eq) |i| pair[0..i] else pair;
        if (!std.mem.eql(u8, k, name)) continue;
        const v = if (eq) |i| pair[i + 1 ..] else "";
        var w: usize = 0;
        var i: usize = 0;
        while (i < v.len and w < out.len) {
            if (v[i] == '+') {
                out[w] = ' ';
                w += 1;
                i += 1;
            } else if (v[i] == '%' and i + 2 < v.len) {
                const hi = std.fmt.charToDigit(v[i + 1], 16) catch {
                    out[w] = v[i];
                    w += 1;
                    i += 1;
                    continue;
                };
                const lo = std.fmt.charToDigit(v[i + 2], 16) catch {
                    out[w] = v[i];
                    w += 1;
                    i += 1;
                    continue;
                };
                out[w] = (hi << 4) | lo;
                w += 1;
                i += 3;
            } else {
                out[w] = v[i];
                w += 1;
                i += 1;
            }
        }
        return out[0..w];
    }
    return null;
}

test "mapSpaKey and urlDecodeQueryParam" {
    try std.testing.expectEqualStrings("index", mapSpaKey("/"));
    try std.testing.expectEqualStrings("index", mapSpaKey("/index.html"));
    try std.testing.expectEqualStrings("styles", mapSpaKey("/styles.css"));
    try std.testing.expectEqualStrings("main", mapSpaKey("/main.js"));
    try std.testing.expectEqualStrings("wasm", mapSpaKey("/converged-core.wasm"));
    try std.testing.expectEqualStrings("app.js", mapSpaKey("/app.js"));

    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("STM32 F4", urlDecodeQueryParam("q=STM32+F4&mode=prefix&limit=20", "q", &buf).?);
    try std.testing.expectEqualStrings("prefix", urlDecodeQueryParam("q=STM32%20F4&mode=prefix", "mode", &buf).?);
    try std.testing.expectEqualStrings("10%20V", urlDecodeQueryParam("q=10%2520V", "q", &buf).?);
    try std.testing.expect(urlDecodeQueryParam("a=1&b=2", "c", &buf) == null);
}
