//! Thin HTTP/3 transport adapter over `wt-core` (`H3Connection`) backed by `http_app.Engine`.
const std = @import("std");
const wt = @import("wt-core");
const app = @import("http_app.zig");
const storage = @import("revolution-abi").storage;

const H3Connection = wt.h3_connection.H3Connection;
const Header = wt.h3_qpack.Header;
const ConnEntry = wt.connection_manager.ConnEntry;

pub const alpn_h3 = "h3";
const max_queued = 16;
const max_stream_buffer_bytes = 512 * storage.kib;

var shared_qpack_scratch: [wt.h3_qpack.SCRATCH_SIZE]u8 = undefined;

const Slot = struct {
    active: bool = false,
    entry_id: u64 = 0,
    stream_id: u64 = 0,
    method: [app.max_method_len]u8 = undefined,
    method_len: usize = 0,
    target: [app.max_path_len]u8 = undefined,
    target_len: usize = 0,
    body: [4096]u8 = undefined,
    body_len: usize = 0,
};

const H3SinkCtx = struct {
    h3c: *H3Connection,
    stream_id: u64,
};

pub const Server = struct {
    engine: *app.Engine,
    slots: [max_queued]Slot = @splat(.{}),
    queue: [max_queued]Slot = undefined,
    q_head: usize = 0,
    q_count: usize = 0,
    active_entry: u64 = 0,
    active_stream: u64 = 0,

    pub fn poll(self: *Server, entries: []*ConnEntry) void {
        for (entries) |entry| {
            if (entry.conn.isClosed() or !entry.conn.isEstablished()) continue;
            if (!std.mem.eql(u8, entry.conn.negotiatedAlpn(), alpn_h3)) continue;
            ensureInit(entry) catch continue;
            const h3c = entry.h3_conn orelse continue;
            self.drainEvents(entry.id, h3c);
        }

        if (self.engine.owner == .h3) {
            if (findH3(entries, self.active_entry)) |h3c| {
                var sctx: H3SinkCtx = .{ .h3c = h3c, .stream_id = self.active_stream };
                _ = self.engine.step(makeSink(&sctx));
            } else {
                self.engine.cancelOwner(.h3);
            }
        }

        while (!self.engine.isBusy() and self.q_count > 0) {
            const req = self.queue[self.q_head];
            self.q_head = (self.q_head + 1) % max_queued;
            self.q_count -= 1;
            const h3c = findH3(entries, req.entry_id) orelse continue;
            self.active_entry = req.entry_id;
            self.active_stream = req.stream_id;
            var sctx: H3SinkCtx = .{ .h3c = h3c, .stream_id = req.stream_id };
            _ = self.engine.start(.h3, .{
                .method = req.method[0..req.method_len],
                .target = req.target[0..req.target_len],
                .body = req.body[0..req.body_len],
            }, makeSink(&sctx));
        }
    }

    fn ensureInit(entry: *ConnEntry) !void {
        if (entry.h3_conn != null) return;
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

    fn findH3(entries: []*ConnEntry, entry_id: u64) ?*H3Connection {
        for (entries) |entry| {
            if (entry.id == entry_id and !entry.conn.isClosed()) return entry.h3_conn;
        }
        return null;
    }

    fn findSlot(self: *Server, entry_id: u64, stream_id: u64) ?*Slot {
        for (&self.slots) |*s| {
            if (s.active and s.entry_id == entry_id and s.stream_id == stream_id) return s;
        }
        return null;
    }

    fn allocSlot(self: *Server, entry_id: u64, stream_id: u64) ?*Slot {
        if (self.findSlot(entry_id, stream_id)) |s| return s;
        for (&self.slots) |*s| {
            if (!s.active) {
                s.* = .{ .active = true, .entry_id = entry_id, .stream_id = stream_id };
                return s;
            }
        }
        return null;
    }

    fn drainEvents(self: *Server, entry_id: u64, h3c: *H3Connection) void {
        var budget: usize = 32;
        while (budget > 0) : (budget -= 1) {
            const event = h3c.poll() catch return orelse break;
            switch (event) {
                .headers => |ev| {
                    var method: []const u8 = "GET";
                    var target: []const u8 = "/";
                    for (ev.headers) |h| {
                        if (std.mem.eql(u8, h.name, ":method")) method = h.value;
                        if (std.mem.eql(u8, h.name, ":path")) target = h.value;
                    }
                    if (method.len > app.max_method_len or target.len > app.max_path_len) {
                        h3c.cancelRequest(ev.stream_id, @backingInt(wt.h3_connection.H3Error.request_rejected));
                        continue;
                    }
                    if (self.allocSlot(entry_id, ev.stream_id)) |slot| {
                        slot.method_len = @min(method.len, app.max_method_len);
                        @memcpy(slot.method[0..slot.method_len], method[0..slot.method_len]);
                        slot.target_len = @min(target.len, app.max_path_len);
                        @memcpy(slot.target[0..slot.target_len], target[0..slot.target_len]);
                        slot.body_len = 0;
                    } else {
                        h3c.cancelRequest(ev.stream_id, @backingInt(wt.h3_connection.H3Error.request_rejected));
                    }
                },
                .data => |ev| {
                    var tmp: [2048]u8 = undefined;
                    while (true) {
                        const n = h3c.recvBody(&tmp);
                        if (n == 0) break;
                        if (self.findSlot(entry_id, ev.stream_id)) |slot| {
                            if (n > slot.body.len - slot.body_len) {
                                slot.active = false;
                                h3c.cancelRequest(ev.stream_id, @backingInt(wt.h3_connection.H3Error.request_rejected));
                                break;
                            }
                            @memcpy(slot.body[slot.body_len..][0..n], tmp[0..n]);
                            slot.body_len += n;
                        }
                    }
                },
                .finished => |stream_id| {
                    if (self.findSlot(entry_id, stream_id)) |slot| {
                        if (self.q_count < max_queued) {
                            self.queue[(self.q_head + self.q_count) % max_queued] = slot.*;
                            self.q_count += 1;
                        } else {
                            h3c.cancelRequest(stream_id, @backingInt(wt.h3_connection.H3Error.request_rejected));
                        }
                        slot.active = false;
                    }
                },
                .request_cancelled => |ev| {
                    if (self.findSlot(entry_id, ev.stream_id)) |slot| slot.active = false;
                    if (self.engine.owner == .h3 and self.active_entry == entry_id and self.active_stream == ev.stream_id) {
                        self.engine.cancelOwner(.h3);
                    }
                },
                else => {},
            }
        }
        h3c.drainDisposalQueue();
    }
};

fn makeSink(ctx: *H3SinkCtx) app.Sink {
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
    const ctx: *H3SinkCtx = @ptrCast(@alignCast(raw));
    if (ctx.h3c.streamBufferedBytes(ctx.stream_id)) |buffered| {
        return buffered < max_stream_buffer_bytes;
    }
    return true;
}

fn sinkSendHeaders(raw: *anyopaque, head: app.ResponseHead) bool {
    const ctx: *H3SinkCtx = @ptrCast(@alignCast(raw));
    var status_buf: [8]u8 = undefined;
    const status_str = std.fmt.bufPrint(&status_buf, "{d}", .{head.status_code}) catch "500";
    var len_buf: [24]u8 = undefined;
    const len_str = std.fmt.bufPrint(&len_buf, "{d}", .{head.content_length}) catch "0";
    var headers: [5]Header = undefined;
    var count: usize = 0;
    headers[count] = .{ .name = ":status", .value = status_str };
    count += 1;
    headers[count] = .{ .name = "content-type", .value = head.content_type };
    count += 1;
    headers[count] = .{ .name = "content-length", .value = len_str };
    count += 1;
    headers[count] = .{ .name = "server", .value = "detonation-wt" };
    count += 1;
    if (head.content_disposition) |disp| {
        headers[count] = .{ .name = "content-disposition", .value = disp };
        count += 1;
    }
    ctx.h3c.sendResponseHeaders(ctx.stream_id, headers[0..count]) catch return false;
    return true;
}

fn sinkSendChunk(raw: *anyopaque, data: []const u8) bool {
    const ctx: *H3SinkCtx = @ptrCast(@alignCast(raw));
    ctx.h3c.sendResponseData(ctx.stream_id, data) catch return false;
    return true;
}

fn sinkFinish(raw: *anyopaque) void {
    const ctx: *H3SinkCtx = @ptrCast(@alignCast(raw));
    ctx.h3c.finishResponse(ctx.stream_id, null) catch {};
}

fn sinkAbort(raw: *anyopaque) void {
    const ctx: *H3SinkCtx = @ptrCast(@alignCast(raw));
    ctx.h3c.cancelRequest(ctx.stream_id, @backingInt(wt.h3_connection.H3Error.internal_error));
}
