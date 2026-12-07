//! Read-only NRPC endpoint served over a WT QUIC connection.
const std = @import("std");
const codec = @import("quic-codec");
const quic = @import("quic-routine");
const rt = @import("rutineset");

pub const port: u16 = 4434;
pub const alpn = [_][]const u8{"solenopsys-rpc/1"};
pub const max_datagram = 1472;
const limits: codec.Frame.Limits = .{ .max_envelope_bytes = 2048, .max_payload_bytes = 2048 };

pub const Gateway = struct {
    protocol: quic.State,
    key: [64]u8,
    snapshot: *const fn (*std.Io.Writer) anyerror!void,
    rx: [max_datagram]u8 = undefined,
    tx: [max_datagram]u8 = undefined,
    rx_busy: bool = false,
    tx_busy: bool = false,
    request: [codec.Frame.header_size + 4096]u8 = undefined,
    length: usize = 0,
    stream_id: ?u64 = null,
    connection_tag: ?u64 = null,
    answered: bool = false,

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
        const entries = self.protocol.role.server.entries.items;
        if (entries.len == 0) {
            self.connection_tag = null;
            return;
        }
        const conn = entries[0].conn;
        // The server assigns an independently generated connection ID.
        const entry_tag = entries[0].id;
        if (self.connection_tag != entry_tag) {
            self.connection_tag = entry_tag;
            self.stream_id = null;
            self.length = 0;
            self.answered = false;
        }
        if (!conn.isEstablished()) return;
        if (self.stream_id == null) {
            var streams = conn.streams.streams.keyIterator();
            self.stream_id = (streams.next() orelse return).*;
        }
        const stream = conn.streams.getStream(self.stream_id.?) orelse return;
        if (self.answered) return;
        while (stream.recv.read()) |bytes| {
            defer conn.allocator.free(bytes);
            if (bytes.len > self.request.len - self.length) {
                stream.send.reset(1);
                self.answered = true;
                return;
            }
            @memcpy(self.request[self.length..][0..bytes.len], bytes);
            self.length += bytes.len;
        }
        if (!stream.recv.allReceived()) return;
        self.answered = true;
        self.reply(conn.allocator, &stream.send) catch stream.send.reset(1);
    }

    fn reply(self: *Gateway, allocator: std.mem.Allocator, stream: anytype) !void {
        const request = (try codec.Frame.decode(self.request[0..self.length], limits)) orelse return error.InvalidRequest;
        if (request.consumed != self.length) return error.InvalidRequest;
        const env = try codec.envelope.decode(request.message.envelope);
        if (env.kind != .request or env.codec != .json or env.request_id.len == 0) return error.InvalidRequest;
        var payload: [16 * 1024]u8 = undefined;
        var writer = std.Io.Writer.fixed(&payload);
        const code: []const u8 = if (env.auth.len != self.key.len or !std.crypto.timing_safe.eql([64]u8, env.auth[0..64].*, self.key))
            "unauthorized"
        else if (!std.mem.eql(u8, env.to.service, "cluster") or !std.mem.eql(u8, env.method, "snapshot"))
            "unknown_method"
        else blk: {
            self.snapshot(&writer) catch break :blk "response_too_large";
            break :blk "";
        };
        const response: codec.envelope.Envelope = .{
            .kind = if (code.len == 0) .response else .@"error",
            .request_id = env.request_id,
            .codec = .json,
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
    }
};
