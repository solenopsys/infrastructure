//! NRPC endpoint served over a WT QUIC connection.
const std = @import("std");
const codec = @import("quic-codec");
const quic = @import("quic-routine");
const wt = @import("wt-core");
const rt = @import("rutineset");
const storage = @import("revolution-abi").storage;
pub const h3_gateway = @import("http/h3_gateway.zig");

pub const port: u16 = 4434;
pub const alpn = [_][]const u8{ "solenopsys-rpc/1", h3_gateway.alpn_h3 };
pub const max_datagram: usize = 8 * storage.kib;

const max_block_b64: usize = std.base64.standard.Encoder.calcSize(storage.max_block_size);
const json_rpc_overhead: usize = storage.min_block_size;
pub const max_payload: usize = std.mem.alignForward(usize, max_block_b64 + json_rpc_overhead, storage.min_block_size);
pub const max_envelope_bytes: usize = 2 * storage.kib;
pub const max_frame_bytes: usize = codec.Frame.header_size + max_envelope_bytes + max_payload;
const limits: codec.Frame.Limits = .{ .max_envelope_bytes = max_envelope_bytes, .max_payload_bytes = max_payload };

// QUIC flow-control windows and limits derived at comptime from `max_frame_bytes`.
pub const quic_stream_window: u64 = std.math.ceilPowerOfTwoAssert(u64, max_frame_bytes);
pub const quic_connection_window: u64 = quic_stream_window * 8;
pub const quic_max_streams_bidi: u64 = 1024;
pub const quic_max_connections: usize = 8;
pub const quic_idle_timeout_ms: u64 = 12 * std.time.ms_per_s;
pub const quic_handshake_timeout_ms: u64 = 4 * std.time.ms_per_s;

// Static BSS response buffer so 1 MiB BuddyBlocks never overflow the boot stack.
var response_payload_buf: [max_payload + json_rpc_overhead]u8 = undefined;

pub const Gateway = struct {
    protocol: quic.State,
    key: [64]u8,
    authorize: ?*const fn (rt.security.Key, []const u8, []const u8, []const u8, []const u8, []const u8) bool,
    submit_security: ?*const fn ([]const u8) bool,
    entropy: *std.Random.ChaCha,
    challenge: ?rt.security.Key = null,
    snapshot: *const fn (*std.Io.Writer) anyerror!void,
    hw: *const fn (*std.Io.Writer) anyerror!void,
    mosaic: Request,
    configuration: Request,
    ptah: Request,
    script: *const fn (u64, []const u8, []const u8, []const u8, *std.Io.Writer) anyerror!?[]const u8,
    h3: ?h3_gateway.Server = null,
    control_port: u16 = 0,
    rx: [max_datagram]u8 = undefined,
    tx: [max_datagram]u8 = undefined,
    rx_busy: bool = false,
    tx_busy: bool = false,
    request: [max_frame_bytes]u8 = undefined,
    length: usize = 0,
    stream_id: u64 = 0,
    echo_mode: bool = false,
    connection_tag: ?u64 = null,
    answered: bool = false,

    const Request = *const fn (u64, []const u8, []const u8, *std.Io.Writer) anyerror!?[]const u8;

    fn peerPort(addr: *const quic.address.layout.sockaddr.storage) u16 {
        const in: *const quic.address.layout.sockaddr.in = @ptrCast(@alignCast(addr));
        return std.mem.bigToNative(u16, in.port);
    }

    pub const DirectTx = struct {
        len: usize,
        port: u16,
    };

    pub fn receiveDirect(self: *Gateway, bytes: []const u8, src_port: u16) void {
        if (bytes.len > self.rx.len) return;
        @memcpy(self.rx[0..bytes.len], bytes);
        const server = self.protocol.role.server;
        var scratch: [max_datagram + 64]u8 = undefined;
        const remote = quic.address.ipv4(.{ 10, 44, 0, 254 }, src_port);
        switch (server.recvDatagram(self.rx[0..bytes.len], remote, self.protocol.local, 0, &scratch)) {
            .send_response => |packet| if (self.protocol.control_length == 0 and packet.len <= self.protocol.control_packet.len) {
                @memcpy(self.protocol.control_packet[0..packet.len], packet);
                self.protocol.control_length = packet.len;
                self.control_port = src_port;
            },
            else => {},
        }
    }

    pub fn pollDirect(self: *Gateway) void {
        self.poll() catch {
            self.answered = true;
        };
    }

    pub fn transmitDirect(self: *Gateway, buffer: []u8) ?DirectTx {
        if (self.protocol.control_length != 0) {
            const length = self.protocol.control_length;
            if (buffer.len < length) return null;
            @memcpy(buffer[0..length], self.protocol.control_packet[0..length]);
            self.protocol.control_length = 0;
            return .{ .len = length, .port = self.control_port };
        }
        const server = self.protocol.role.server;
        for (server.entries.items) |entry| {
            if (entry.conn.isClosed()) continue;
            const n = entry.conn.send(buffer) catch 0;
            if (n != 0) return .{ .len = n, .port = peerPort(&entry.conn.paths[0].peer_addr) };
        }
        return null;
    }

    pub fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
        const gate = context.data(Gateway);
        var descriptor = context.routine.*;
        descriptor.user_data = &gate.protocol;
        try quic.State.handle(.{ .runtime = context.runtime, .routine = &descriptor }, message);
        gate.poll() catch {
            // A malformed stream may fail without affecting the operational mesh.
            gate.answered = true;
        };
    }

    fn poll(self: *Gateway) !void {
        const server = self.protocol.role.server;
        // Evict closed connections so fresh clients are never blocked by stale slots.
        var idx: usize = 0;
        var evicted = false;
        while (idx < server.entries.items.len) {
            if (server.entries.items[idx].conn.isClosed()) {
                server.removeConnection(server.entries.items[idx]);
                evicted = true;
            } else {
                idx += 1;
            }
        }
        if (evicted) server.freeDeadEntries();
        const entries = server.entries.items;
        if (entries.len == 0) {
            self.connection_tag = null;
            return;
        }

        // Poll native HTTP/3 connections (ALPN "h3").
        if (self.h3) |*h3| h3.poll(entries);

        // Find the latest established NRPC connection (ALPN "solenopsys-rpc/1").
        var rpc_entry: ?*wt.connection_manager.ConnEntry = null;
        var ri = entries.len;
        while (ri > 0) {
            ri -= 1;
            const e = entries[ri];
            if (!e.conn.isEstablished()) continue;
            if (std.mem.eql(u8, e.conn.negotiatedAlpn(), h3_gateway.alpn_h3)) continue;
            rpc_entry = e;
            break;
        }
        const entry = rpc_entry orelse return;
        const conn = entry.conn;
        // The server assigns an independently generated connection ID.
        const entry_tag = entry.id;
        if (self.connection_tag != entry_tag) {
            self.challenge = null;
            self.connection_tag = entry_tag;
            self.stream_id = 0;
            self.length = 0;
            self.echo_mode = false;
            self.answered = false;
        }
        if (!conn.isEstablished()) return;
        conn.streams.drainDisposalQueue();
        // Support multiple sequential client-initiated bidirectional streams (0, 4, 8, ...)
        // on the same established QUIC connection without repeating the TLS 1.3 handshake.
        while (true) {
            const stream = conn.streams.getStream(self.stream_id) orelse return;
            if (self.echo_mode) {
                while (stream.recv.read()) |bytes| {
                    defer conn.allocator.free(bytes);
                    stream.send.writeData(bytes) catch {
                        stream.send.reset(1);
                        self.echo_mode = false;
                        return;
                    };
                }
                if (stream.recv.allReceived()) {
                    stream.send.close();
                    self.echo_mode = false;
                    self.stream_id += 4;
                }
                return;
            }
            while (stream.recv.read()) |bytes| {
                defer conn.allocator.free(bytes);
                if (self.authorize == null and self.length == 0 and bytes.len >= 4 and std.mem.eql(u8, bytes[0..4], "ECHO")) {
                    self.echo_mode = true;
                    stream.send.writeData(bytes) catch {
                        stream.send.reset(1);
                        self.echo_mode = false;
                        return;
                    };
                    break;
                }
                if (bytes.len > self.request.len - self.length) {
                    stream.send.reset(1);
                    self.stream_id += 4;
                    self.length = 0;
                    return;
                }
                @memcpy(self.request[self.length..][0..bytes.len], bytes);
                self.length += bytes.len;
            }
            if (self.echo_mode) continue;
            if (!stream.recv.allReceived()) return;
            const call_id: u64 = (entry_tag << 32) | (self.stream_id & 0xffff_ffff);
            const done = self.reply(conn.allocator, call_id, &stream.send) catch blk: {
                stream.send.reset(1);
                break :blk true;
            };
            if (!done) return;
            self.stream_id += 4;
            self.length = 0;
        }
    }

    fn reply(self: *Gateway, allocator: std.mem.Allocator, call_id: u64, stream: anytype) !bool {
        const request = (try codec.Frame.decode(self.request[0..self.length], limits)) orelse return error.InvalidRequest;
        if (request.consumed != self.length) return error.InvalidRequest;
        const env = try codec.envelope.decode(request.message.envelope);
        if (env.kind != .request or env.request_id.len == 0) return error.InvalidRequest;
        var writer = std.Io.Writer.fixed(&response_payload_buf);
        const security = self.authorize != null and std.mem.eql(u8, env.to.service, "security");
        const challenge = security and std.mem.eql(u8, env.method, "challenge");
        // A pending asynchronous call retains its challenge only on this stream.
        const code: []const u8 = if (challenge) blk: {
            var nonce: rt.security.Key = undefined;
            self.entropy.fill(&nonce);
            self.challenge = nonce;
            try writer.print("\"{s}\"", .{std.fmt.bytesToHex(nonce, .lower)});
            break :blk "";
        } else if (security and std.mem.eql(u8, env.method, "change")) blk: {
            if (!self.submit_security.?(request.message.payload)) break :blk "rejected";
            try writer.writeAll("{\"queued\":true}");
            break :blk "";
        } else if (if (self.authorize) |check|
            self.challenge == null or !check(self.challenge.?, env.to.service, env.method, env.request_id, request.message.payload, env.auth)
        else
            env.auth.len != self.key.len or !std.crypto.timing_safe.eql([64]u8, env.auth[0..64].*, self.key))
            "unauthorized"
        else if (std.mem.eql(u8, env.to.service, "ptah"))
            (try self.ptah(call_id, env.method, request.message.payload, &writer)) orelse return false
        else if (std.mem.eql(u8, env.to.service, "mosaic"))
            (try self.mosaic(call_id, env.method, request.message.payload, &writer)) orelse return false
        else if (std.mem.eql(u8, env.to.service, "config"))
            (try self.configuration(call_id, env.method, request.message.payload, &writer)) orelse return false
        else if (std.mem.eql(u8, env.to.service, "hw") and std.mem.eql(u8, env.method, "get")) blk: {
            self.hw(&writer) catch break :blk "unavailable";
            break :blk "";
        } else if (std.mem.eql(u8, env.to.service, "echo")) blk: {
            writer.writeAll(request.message.payload) catch break :blk "response_too_large";
            break :blk "";
        } else if (std.mem.eql(u8, env.to.service, "cluster") and std.mem.eql(u8, env.method, "snapshot")) blk: {
            self.snapshot(&writer) catch break :blk "response_too_large";
            break :blk "";
        } else (try self.script(call_id, env.to.service, env.method, request.message.payload, &writer)) orelse return false;
        if (!challenge) self.challenge = null;
        const response: codec.envelope.Envelope = .{
            .kind = if (code.len == 0) .response else .@"error",
            .request_id = env.request_id,
            .codec = if (code.len == 0 and std.mem.eql(u8, env.to.service, "mosaic") and std.mem.eql(u8, env.method, "get_raw")) .raw else .json,
            .fin = true,
            .error_code = code,
        };
        var envelope_bytes: [2304]u8 = undefined;
        const encoded = try codec.envelope.encode(&response, &envelope_bytes);
        const frame = try codec.Frame.encodeAlloc(allocator, .{
            .envelope = encoded,
            .payload = if (code.len == 0) writer.buffered() else "{}",
        }, .{});
        defer allocator.free(frame);
        try stream.writeData(frame);
        stream.close();
        return true;
    }
};
