//! Transport-agnostic HTTP application engine for Detonation.
//!
//! Resolves requests strictly from the site's root JSON BuddyBlock referenced by
//! Config `/http/site` (a 64-char hex SHA-256). No demo-specific routes are
//! hardcoded in the kernel: both static files (`files`) and dynamic routes
//! (`routes`) are declared in that root JSON block and reference Mosaic blocks
//! and zRun services.
//!
//! Both `h3_gateway.zig` (HTTP/3 over `wt`) and `http1_gateway.zig` (HTTP/1.1
//! over `tcp_stack.zig`) share a single `Engine` instance and one set of BSS
//! buffers via the `Sink` interface.
const std = @import("std");
const lz4 = @import("lz4_routine.zig");
const storage = @import("revolution-abi").storage;

pub const max_path_len = 512;
pub const max_method_len = 8;
pub const max_blocks_per_blob = 64;

// Single shared set of static BSS buffers (never allocated on the boot stack).
var site_buf: [64 * storage.kib]u8 = undefined;
var block_buf: [storage.max_block_size]u8 = undefined;
var decomp_buf: [storage.max_block_size]u8 = undefined;
var json_buf: [64 * storage.kib]u8 = undefined;
var arg_buf: [8 * storage.kib]u8 = undefined;

pub const Result = struct {
    status: u16,
    body: []const u8 = &.{},
    content_type: []const u8 = "application/octet-stream",
};

pub const Callbacks = struct {
    ingress: ?*const fn (u64, OwnerTag, Request) ?Result = null,
    read_setting: *const fn (pointer: []const u8, writer: *std.Io.Writer) anyerror!bool,
    mosaic: *const fn (call_id: u64, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8,
    script: *const fn (call_id: u64, service: []const u8, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8,
    hw: *const fn (buf: *[storage.min_block_size]u8) anyerror!usize,
    node_number: *const fn () u8,
    fresh_nodes: *const fn () u8,
};

pub const ResponseHead = struct {
    status_code: u16,
    content_type: []const u8,
    content_length: usize,
    content_disposition: ?[]const u8 = null,
};

/// Minimal transport sink implemented by `h3_gateway` and `http1_gateway`.
pub const Sink = struct {
    ctx: *anyopaque,
    can_write: *const fn (ctx: *anyopaque) bool,
    send_headers: *const fn (ctx: *anyopaque, head: ResponseHead) bool,
    send_chunk: *const fn (ctx: *anyopaque, data: []const u8) bool,
    finish: *const fn (ctx: *anyopaque) void,
    abort: *const fn (ctx: *anyopaque) void,
};

pub const Request = struct {
    method: []const u8,
    target: []const u8,
    body: []const u8 = &.{},
};

pub const OwnerTag = enum { none, h3, http1 };

const Phase = enum {
    idle,
    ingress_wait,
    fetch_site,
    script_wait,
    blob_manifest_wait,
    blob_meta_wait,
    stream_blocks,
};

pub const Engine = struct {
    callbacks: Callbacks,
    owner: OwnerTag = .none,
    phase: Phase = .idle,
    next_call_seq: u64 = 1,
    call_id: u64 = 0,

    // Cached site root JSON block (invalidated automatically when /http/site changes).
    cached_site_hash: [32]u8 = @splat(0),
    cached_site_len: usize = 0,
    has_cached_site: bool = false,
    pending_site_hash: [32]u8 = @splat(0),

    // Active request copy (kept alive while waiting for site root block).
    req_method: [max_method_len]u8 = undefined,
    req_method_len: usize = 0,
    req_target: [max_path_len]u8 = undefined,
    req_target_len: usize = 0,
    req_body: [8 * storage.kib]u8 = undefined,
    req_body_len: usize = 0,
    is_head: bool = false,

    // Script invocation state.
    service: [64]u8 = undefined,
    service_len: usize = 0,
    script_method: [64]u8 = undefined,
    script_method_len: usize = 0,
    args_len: usize = 0,

    // Blob / file streaming state.
    param_buf: [128]u8 = undefined,
    param_len: usize = 0,
    meta_field: [32]u8 = undefined,
    meta_field_len: usize = 0,
    blob_mime: [64]u8 = undefined,
    blob_mime_len: usize = 0,
    blob_disp_inline: bool = false,
    meta_hash: [32]u8 = undefined,
    block_hashes: [max_blocks_per_blob][32]u8 = undefined,
    block_count: usize = 0,
    block_idx: usize = 0,
    codec_lz4: bool = true,
    raw_size: usize = 0,
    bytes_sent: usize = 0,

    pub fn isBusy(self: *const Engine) bool {
        return self.phase != .idle;
    }

    pub fn cancelOwner(self: *Engine, owner: OwnerTag) void {
        if (self.owner == owner) {
            self.phase = .idle;
            self.owner = .none;
        }
    }

    fn nextCallId(self: *Engine) u64 {
        const seq = self.next_call_seq;
        self.next_call_seq +%= 1;
        return (@as(u64, 1) << 63) | seq;
    }

    /// Start handling a request. Returns `true` if finished synchronously,
    /// `false` if async work is in progress (call `step()` on subsequent ticks).
    pub fn start(self: *Engine, owner: OwnerTag, req: Request, sink: Sink) bool {
        self.owner = owner;
        self.req_method_len = @min(req.method.len, max_method_len);
        @memcpy(self.req_method[0..self.req_method_len], req.method[0..self.req_method_len]);
        self.req_target_len = @min(req.target.len, max_path_len);
        @memcpy(self.req_target[0..self.req_target_len], req.target[0..self.req_target_len]);
        self.req_body_len = @min(req.body.len, self.req_body.len);
        @memcpy(self.req_body[0..self.req_body_len], req.body[0..self.req_body_len]);
        self.is_head = std.mem.eql(u8, req.method, "HEAD");

        if (self.callbacks.ingress != null) {
            self.phase = .ingress_wait;
            self.call_id = self.nextCallId();
            return self.step(sink);
        }

        const target = self.req_target[0..self.req_target_len];
        const q_idx = std.mem.indexOfScalar(u8, target, '?');
        const path = if (q_idx) |i| target[0..i] else target;

        if (std.mem.eql(u8, req.method, "OPTIONS")) {
            _ = sink.send_headers(sink.ctx, .{ .status_code = 204, .content_type = "text/plain", .content_length = 0 });
            sink.finish(sink.ctx);
            self.done();
            return true;
        }

        // Built-in /hw health/boot page is always available even before any site is published.
        if (std.mem.eql(u8, path, "/hw")) {
            self.serveHw(sink);
            return true;
        }

        // Check /http/site root block hash in replicated settings.
        if (self.readSiteHash()) |site_hash| {
            if (!self.has_cached_site or !std.mem.eql(u8, &self.cached_site_hash, &site_hash)) {
                self.pending_site_hash = site_hash;
                self.call_id = self.nextCallId();
                self.phase = .fetch_site;
                return self.step(sink);
            }
            return self.dispatchWithSite(sink);
        }

        // No site configured yet: serve built-in /hw on root "/".
        if (std.mem.eql(u8, path, "/") and (std.mem.eql(u8, req.method, "GET") or self.is_head)) {
            self.serveHw(sink);
            return true;
        }

        self.sendError(sink, 404, "not_found");
        return true;
    }

    /// Advance active async request. Returns `true` once completed/idle.
    pub fn step(self: *Engine, sink: Sink) bool {
        switch (self.phase) {
            .idle => return true,
            .ingress_wait => {
                const reply = self.callbacks.ingress.?(self.call_id, self.owner, .{
                    .method = self.req_method[0..self.req_method_len],
                    .target = self.req_target[0..self.req_target_len],
                    .body = self.req_body[0..self.req_body_len],
                }) orelse return false;
                self.sendBytes(sink, reply.status, reply.content_type, reply.body);
                return true;
            },
            .fetch_site => {
                var w = std.Io.Writer.fixed(&block_buf);
                const result = self.callbacks.mosaic(self.call_id, "get_raw", &self.pending_site_hash, &w) catch {
                    self.sendError(sink, 503, "site_unavailable");
                    return true;
                } orelse return false;

                if (result.len != 0) {
                    self.sendError(sink, 503, result);
                    return true;
                }
                const trimmed = std.mem.trimEnd(u8, w.buffered(), "\x00");
                if (trimmed.len > site_buf.len) {
                    self.sendError(sink, 500, "site_too_large");
                    return true;
                }
                @memcpy(site_buf[0..trimmed.len], trimmed);
                self.cached_site_hash = self.pending_site_hash;
                self.cached_site_len = trimmed.len;
                self.has_cached_site = true;
                self.phase = .idle;
                return self.dispatchWithSite(sink);
            },
            .script_wait => {
                var w = std.Io.Writer.fixed(&json_buf);
                const result = self.callbacks.script(
                    self.call_id,
                    self.service[0..self.service_len],
                    self.script_method[0..self.script_method_len],
                    arg_buf[0..self.args_len],
                    &w,
                ) catch {
                    self.sendError(sink, 500, "script_error");
                    return true;
                } orelse return false;

                if (result.len != 0) {
                    self.sendError(sink, 500, result);
                } else {
                    self.sendBytes(sink, 200, "application/json", w.buffered());
                }
                return true;
            },
            .blob_manifest_wait => {
                var w = std.Io.Writer.fixed(&json_buf);
                const result = self.callbacks.script(
                    self.call_id,
                    self.service[0..self.service_len],
                    self.script_method[0..self.script_method_len],
                    arg_buf[0..self.args_len],
                    &w,
                ) catch {
                    self.sendError(sink, 500, "manifest_error");
                    return true;
                } orelse return false;

                if (result.len != 0) {
                    self.sendError(sink, 404, result);
                    return true;
                }
                var arena_buf: [8 * storage.kib]u8 = undefined;
                var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
                const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), w.buffered(), .{}) catch {
                    self.sendError(sink, 404, "manifest_not_found");
                    return true;
                };
                const field_name = if (self.meta_field_len > 0) self.meta_field[0..self.meta_field_len] else "meta";
                const meta_hex = extractFieldString(parsed, field_name) orelse {
                    self.sendError(sink, 404, "manifest_not_found");
                    return true;
                };
                if (meta_hex.len != 64) {
                    self.sendError(sink, 500, "invalid_meta_hash");
                    return true;
                }
                _ = std.fmt.hexToBytes(&self.meta_hash, meta_hex) catch {
                    self.sendError(sink, 500, "invalid_meta_hash");
                    return true;
                };
                self.call_id = self.nextCallId();
                self.phase = .blob_meta_wait;
                return self.step(sink);
            },
            .blob_meta_wait => {
                var w = std.Io.Writer.fixed(&block_buf);
                const result = self.callbacks.mosaic(self.call_id, "get_raw", &self.meta_hash, &w) catch {
                    self.sendError(sink, 500, "mosaic_error");
                    return true;
                } orelse return false;

                if (result.len != 0) {
                    self.sendError(sink, 404, result);
                    return true;
                }
                const trimmed = std.mem.trimEnd(u8, w.buffered(), "\x00");
                var arena_buf: [32 * storage.kib]u8 = undefined;
                var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
                const parsed = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), trimmed, .{}) catch {
                    self.sendError(sink, 500, "invalid_blob_meta");
                    return true;
                };
                if (!self.loadBlobDescriptor(parsed)) {
                    self.sendError(sink, 500, "invalid_blob_blocks");
                    return true;
                }
                const mime: []const u8 = if (parsed == .object) blk: {
                    if (parsed.object.get("mime")) |m| if (m == .string and m.string.len > 0) break :blk m.string;
                    break :blk if (self.blob_mime_len > 0) self.blob_mime[0..self.blob_mime_len] else "application/octet-stream";
                } else "application/octet-stream";

                var disp_buf: [160]u8 = undefined;
                const disp: ?[]const u8 = if (self.blob_disp_inline) blk: {
                    const fname: []const u8 = if (parsed == .object) fblk: {
                        if (parsed.object.get("filename")) |f| if (f == .string and f.string.len > 0) break :fblk f.string;
                        break :fblk self.param_buf[0..self.param_len];
                    } else self.param_buf[0..self.param_len];
                    break :blk std.fmt.bufPrint(&disp_buf, "inline; filename=\"{s}\"", .{fname}) catch "inline";
                } else null;

                if (!sink.send_headers(sink.ctx, .{
                    .status_code = 200,
                    .content_type = mime,
                    .content_length = self.raw_size,
                    .content_disposition = disp,
                })) {
                    self.done();
                    return true;
                }
                if (self.is_head) {
                    sink.finish(sink.ctx);
                    self.done();
                    return true;
                }
                self.call_id = self.nextCallId();
                self.phase = .stream_blocks;
                return self.step(sink);
            },
            .stream_blocks => {
                while (self.block_idx < self.block_count) {
                    if (!sink.can_write(sink.ctx)) return false;

                    var w = std.Io.Writer.fixed(&block_buf);
                    const result = self.callbacks.mosaic(
                        self.call_id,
                        "get_raw",
                        &self.block_hashes[self.block_idx],
                        &w,
                    ) catch {
                        sink.abort(sink.ctx);
                        self.done();
                        return true;
                    } orelse return false;

                    if (result.len != 0) {
                        sink.abort(sink.ctx);
                        self.done();
                        return true;
                    }

                    const raw_block = w.buffered();
                    const chunk: []const u8 = if (self.codec_lz4) blk: {
                        if (raw_block.len < 8) {
                            sink.abort(sink.ctx);
                            self.done();
                            return true;
                        }
                        const comp_len = std.mem.readInt(u32, raw_block[0..4], .little);
                        const orig_len = std.mem.readInt(u32, raw_block[4..8], .little);
                        if (8 + comp_len > raw_block.len or orig_len > decomp_buf.len) {
                            sink.abort(sink.ctx);
                            self.done();
                            return true;
                        }
                        const written = lz4.decompressBlock(raw_block[8..][0..comp_len], decomp_buf[0..orig_len]) catch {
                            sink.abort(sink.ctx);
                            self.done();
                            return true;
                        };
                        break :blk decomp_buf[0..written];
                    } else blk: {
                        const rem = self.raw_size -| self.bytes_sent;
                        break :blk raw_block[0..@min(raw_block.len, rem)];
                    };

                    self.bytes_sent += chunk.len;
                    self.block_idx += 1;
                    self.call_id = self.nextCallId();
                    if (!sink.send_chunk(sink.ctx, chunk)) {
                        self.done();
                        return true;
                    }
                    // Yield if the transport needs a completion callback before the next chunk (e.g. TCP).
                    if (!sink.can_write(sink.ctx)) return false;
                }

                sink.finish(sink.ctx);
                self.done();
                return true;
            },
        }
    }

    fn done(self: *Engine) void {
        self.phase = .idle;
        self.owner = .none;
    }

    fn readSiteHash(self: *Engine) ?[32]u8 {
        var tmp: [128]u8 = undefined;
        var w = std.Io.Writer.fixed(&tmp);
        const found = self.callbacks.read_setting("/http/site", &w) catch return null;
        if (!found) return null;
        const raw = std.mem.trim(u8, w.buffered(), " \t\r\n");
        if (raw.len != 66 or raw[0] != '"' or raw[65] != '"') return null;
        var hash: [32]u8 = undefined;
        _ = std.fmt.hexToBytes(&hash, raw[1..65]) catch return null;
        return hash;
    }

    fn dispatchWithSite(self: *Engine, sink: Sink) bool {
        const method = self.req_method[0..self.req_method_len];
        const target = self.req_target[0..self.req_target_len];
        const q_idx = std.mem.indexOfScalar(u8, target, '?');
        const path = if (q_idx) |i| target[0..i] else target;
        const query = if (q_idx) |i| target[i + 1 ..] else "";

        var arena_buf: [48 * storage.kib]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
        const site = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), site_buf[0..self.cached_site_len], .{}) catch {
            self.sendError(sink, 500, "invalid_site_manifest");
            return true;
        };
        if (site != .object) {
            self.sendError(sink, 500, "invalid_site_manifest");
            return true;
        }

        // 1. Check declared dynamic routes in site root JSON.
        if (site.object.get("routes")) |routes_val| {
            if (routes_val == .array) {
                for (routes_val.array.items) |route| {
                    if (route != .object) continue;
                    const match = matchRoute(route.object, method, path) orelse continue;
                    return self.executeRoute(route.object, match, query, sink);
                }
            }
        }

        // 2. Check declared static files in site root JSON.
        if (std.mem.eql(u8, method, "GET") or self.is_head) {
            if (site.object.get("files")) |files_val| {
                if (files_val == .object) {
                    if (files_val.object.get(path)) |file_entry| {
                        return self.startStaticFile(file_entry, sink);
                    }
                }
            }
        }

        self.sendError(sink, 404, "not_found");
        return true;
    }

    fn executeRoute(self: *Engine, route: std.json.ObjectMap, param: []const u8, query: []const u8, sink: Sink) bool {
        const kind_val = route.get("kind") orelse {
            self.sendError(sink, 500, "invalid_route");
            return true;
        };
        if (kind_val != .string) {
            self.sendError(sink, 500, "invalid_route");
            return true;
        }
        const kind = kind_val.string;

        if (std.mem.eql(u8, kind, "cluster_info")) {
            var w = std.Io.Writer.fixed(&json_buf);
            std.json.Stringify.value(.{
                .node = self.callbacks.node_number(),
                .nodes_online = self.callbacks.fresh_nodes(),
                .total_parts = @as(u32, 0),
            }, .{}, &w) catch {
                self.sendError(sink, 500, "encode_error");
                return true;
            };
            self.sendBytes(sink, 200, "application/json", w.buffered());
            return true;
        }

        if (std.mem.eql(u8, kind, "script")) {
            const svc = getStr(route, "service") orelse {
                self.sendError(sink, 500, "invalid_route");
                return true;
            };
            const sm = getStr(route, "script_method") orelse {
                self.sendError(sink, 500, "invalid_route");
                return true;
            };
            const args_len = buildScriptArgs(route, param, query, self.req_body[0..self.req_body_len], &arg_buf) catch {
                self.sendError(sink, 400, "bad_args");
                return true;
            };
            self.setScriptTarget(svc, sm, args_len);
            self.call_id = self.nextCallId();
            self.phase = .script_wait;
            return self.step(sink);
        }

        if (std.mem.eql(u8, kind, "script_blob")) {
            const svc = getStr(route, "service") orelse {
                self.sendError(sink, 500, "invalid_route");
                return true;
            };
            const sm = getStr(route, "script_method") orelse {
                self.sendError(sink, 500, "invalid_route");
                return true;
            };
            if (param.len == 0 or param.len > self.param_buf.len) {
                self.sendError(sink, 400, "invalid_param");
                return true;
            }
            if (route.get("param_hex")) |ph| {
                if (ph == .bool and ph.bool and !isHex(param)) {
                    self.sendError(sink, 400, "invalid_param");
                    return true;
                }
            }
            // Normalize hex/key param to lowercase when requested.
            const lower = if (route.get("param_lower")) |pl| (pl == .bool and pl.bool) else false;
            for (param, 0..) |ch, i| {
                self.param_buf[i] = if (lower) std.ascii.toLower(ch) else ch;
            }
            self.param_len = param.len;

            var w = std.Io.Writer.fixed(&arg_buf);
            std.json.Stringify.value(.{self.param_buf[0..self.param_len]}, .{}, &w) catch {
                self.sendError(sink, 500, "encode_error");
                return true;
            };
            self.setScriptTarget(svc, sm, w.buffered().len);

            const mf = getStr(route, "meta_field") orelse "meta";
            self.meta_field_len = @min(mf.len, self.meta_field.len);
            @memcpy(self.meta_field[0..self.meta_field_len], mf[0..self.meta_field_len]);

            const mime = getStr(route, "mime") orelse "application/octet-stream";
            self.blob_mime_len = @min(mime.len, self.blob_mime.len);
            @memcpy(self.blob_mime[0..self.blob_mime_len], mime[0..self.blob_mime_len]);

            const disp = getStr(route, "disposition") orelse "";
            self.blob_disp_inline = std.mem.eql(u8, disp, "inline");

            self.call_id = self.nextCallId();
            self.phase = .blob_manifest_wait;
            return self.step(sink);
        }

        self.sendError(sink, 500, "unknown_route_kind");
        return true;
    }

    fn setScriptTarget(self: *Engine, service: []const u8, script_method: []const u8, args_len: usize) void {
        self.service_len = @min(service.len, self.service.len);
        @memcpy(self.service[0..self.service_len], service[0..self.service_len]);
        self.script_method_len = @min(script_method.len, self.script_method.len);
        @memcpy(self.script_method[0..self.script_method_len], script_method[0..self.script_method_len]);
        self.args_len = args_len;
    }

    fn loadBlobDescriptor(self: *Engine, entry: std.json.Value) bool {
        if (entry != .object) return false;
        const raw_size_val = entry.object.get("raw_size") orelse return false;
        const blocks_val = entry.object.get("blocks") orelse return false;
        if (raw_size_val != .integer or blocks_val != .array) return false;
        const items = blocks_val.array.items;
        if (items.len == 0 or items.len > max_blocks_per_blob) return false;

        var is_lz4 = true;
        if (entry.object.get("codec")) |c| {
            if (c == .string) is_lz4 = std.mem.eql(u8, c.string, "lz4");
        }
        for (items, 0..) |b, i| {
            if (b != .string or b.string.len != 64) return false;
            _ = std.fmt.hexToBytes(&self.block_hashes[i], b.string) catch return false;
        }
        self.block_count = items.len;
        self.block_idx = 0;
        self.codec_lz4 = is_lz4;
        self.raw_size = @intCast(raw_size_val.integer);
        self.bytes_sent = 0;
        return true;
    }

    fn startStaticFile(self: *Engine, entry: std.json.Value, sink: Sink) bool {
        if (!self.loadBlobDescriptor(entry)) {
            self.sendError(sink, 500, "invalid_file_entry");
            return true;
        }
        const mime = getStr(entry.object, "mime") orelse "application/octet-stream";
        if (!sink.send_headers(sink.ctx, .{
            .status_code = 200,
            .content_type = mime,
            .content_length = self.raw_size,
        })) {
            self.done();
            return true;
        }
        if (self.is_head) {
            sink.finish(sink.ctx);
            self.done();
            return true;
        }
        self.call_id = self.nextCallId();
        self.phase = .stream_blocks;
        return self.step(sink);
    }

    fn serveHw(self: *Engine, sink: Sink) void {
        var hw_buf: [storage.min_block_size]u8 = undefined;
        const len = self.callbacks.hw(&hw_buf) catch {
            self.sendError(sink, 503, "hw_unavailable");
            return;
        };
        self.sendBytes(sink, 200, "text/html; charset=utf-8", hw_buf[0..len]);
    }

    fn sendBytes(self: *Engine, sink: Sink, status: u16, content_type: []const u8, body: []const u8) void {
        if (!sink.send_headers(sink.ctx, .{
            .status_code = status,
            .content_type = content_type,
            .content_length = body.len,
        })) {
            self.done();
            return;
        }
        if (body.len > 0 and !self.is_head) {
            _ = sink.send_chunk(sink.ctx, body);
        }
        sink.finish(sink.ctx);
        self.done();
    }

    fn sendError(self: *Engine, sink: Sink, status: u16, code: []const u8) void {
        var buf: [256]u8 = undefined;
        var w = std.Io.Writer.fixed(&buf);
        std.json.Stringify.value(.{ .@"error" = code }, .{}, &w) catch {
            self.done();
            return;
        };
        self.sendBytes(sink, status, "application/json", w.buffered());
    }
};

fn getStr(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = obj.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

fn extractFieldString(val: std.json.Value, field: []const u8) ?[]const u8 {
    if (val != .object) return null;
    if (val.object.get(field)) |direct| {
        if (direct == .string) return direct.string;
    }
    if (val.object.get("value")) |inner| {
        if (inner == .object) {
            if (inner.object.get(field)) |f| {
                if (f == .string) return f.string;
            }
        }
    }
    return null;
}

fn matchRoute(route: std.json.ObjectMap, method: []const u8, path: []const u8) ?[]const u8 {
    if (getStr(route, "method")) |m| {
        if (!std.mem.eql(u8, m, method)) return null;
    }
    if (getStr(route, "path")) |exact| {
        return if (std.mem.eql(u8, path, exact)) "" else null;
    }
    if (getStr(route, "prefix")) |prefix| {
        if (!std.mem.startsWith(u8, path, prefix)) return null;
        const suffix = getStr(route, "suffix") orelse "";
        if (!std.mem.endsWith(u8, path, suffix)) return null;
        if (path.len < prefix.len + suffix.len) return null;
        return path[prefix.len .. path.len - suffix.len];
    }
    return null;
}

fn buildScriptArgs(route: std.json.ObjectMap, param: []const u8, query: []const u8, body: []const u8, out: []u8) !usize {
    const args_spec = route.get("args") orelse {
        if (body.len > 0) {
            if (body.len > out.len) return error.NoSpaceLeft;
            @memcpy(out[0..body.len], body);
            return body.len;
        }
        @memcpy(out[0..2], "[]");
        return 2;
    };
    if (args_spec != .array) return error.InvalidSpec;

    var w = std.Io.Writer.fixed(out);
    try w.writeByte('[');
    for (args_spec.array.items, 0..) |item, idx| {
        if (idx > 0) try w.writeByte(',');
        if (item != .object) return error.InvalidSpec;
        if (getStr(item.object, "query")) |qname| {
            var dec_buf: [256]u8 = undefined;
            const raw_opt = urlDecodeQueryParam(query, qname, &dec_buf);
            const is_int = if (getStr(item.object, "type")) |t| std.mem.eql(u8, t, "int") else false;
            if (is_int) {
                const def_val: i64 = if (item.object.get("default")) |d| (if (d == .integer) d.integer else 0) else 0;
                const parsed = if (raw_opt) |s| (std.fmt.parseInt(i64, s, 10) catch def_val) else def_val;
                try std.json.Stringify.value(parsed, .{}, &w);
            } else {
                const def_str = getStr(item.object, "default") orelse "";
                try std.json.Stringify.value(raw_opt orelse def_str, .{}, &w);
            }
        } else if (item.object.get("param") != null) {
            try std.json.Stringify.value(param, .{}, &w);
        } else if (item.object.get("body") != null) {
            try w.writeAll(if (body.len > 0) body else "null");
        } else {
            try w.writeAll("null");
        }
    }
    try w.writeByte(']');
    return w.buffered().len;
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

test "declarative route matching and script args from site root JSON" {
    const sample_route =
        \\{"method":"GET","path":"/api/search","kind":"script","service":"svc","script_method":"search","args":[{"query":"q","default":""},{"query":"limit","type":"int","default":30},{"query":"mode","default":"prefix"}]}
    ;
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, sample_route, .{});
    defer parsed.deinit();

    try std.testing.expect(matchRoute(parsed.value.object, "GET", "/api/search") != null);
    try std.testing.expect(matchRoute(parsed.value.object, "POST", "/api/search") == null);
    try std.testing.expect(matchRoute(parsed.value.object, "GET", "/other") == null);

    var out: [256]u8 = undefined;
    const n = try buildScriptArgs(parsed.value.object, "", "q=STM32+F4&limit=10", "", &out);
    try std.testing.expectEqualStrings("[\"STM32 F4\",10,\"prefix\"]", out[0..n]);

    const blob_route =
        \\{"method":"GET","prefix":"/api/blob/","suffix":".pdf","kind":"script_blob"}
    ;
    var bparsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, blob_route, .{});
    defer bparsed.deinit();
    try std.testing.expectEqualStrings("abc123", matchRoute(bparsed.value.object, "GET", "/api/blob/abc123.pdf").?);
    try std.testing.expect(matchRoute(bparsed.value.object, "GET", "/api/blob/abc123.png") == null);
}
