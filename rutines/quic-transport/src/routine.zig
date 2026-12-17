//! One established or handshaking QUIC connection per instance. UDP owns the
//! packet pool and supplies each RX or TX block over the command ring.
const rt = @import("rutineset");
const quic = @import("wt-core");

pub const Connection = quic.connection.Connection;
pub const ConnectionManager = quic.connection_manager.ConnectionManager;
pub const address = quic.address;
pub const ClientConfig = quic.connection.ConnectionConfig;
pub const TlsConfig = quic.tls13.TlsConfig;
pub const connectInto = quic.connection.connectInto;

pub const Kind = enum(u16) {
    receive = 0x7100,
    transmit_buffer,
    timer,
    received,
    transmit_ready,
};

pub const State = struct {
    role: union(enum) {
        client: *Connection,
        server: *ConnectionManager,
    },
    local: address.layout.sockaddr.storage,
    remote: address.layout.sockaddr.storage,
    control_packet: [1500]u8 = undefined,
    control_length: usize = 0,
    udp: rt.Endpoint,
    timer: rt.Endpoint,

    pub fn descriptor(self: *State, endpoint: rt.Endpoint) rt.Routine {
        return .{ .endpoint = endpoint, .handle = handle, .user_data = self };
    }

    pub fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
        const self = context.data(State);
        if (message.flags & rt.delivery_error != 0) return;

        switch (message.kind) {
            @backingInt(Kind.receive), @backingInt(Kind.transmit_buffer) => {
                var reply = rt.Message{
                    .target = message.source,
                    .kind = @backingInt(if (message.kind == @backingInt(Kind.receive)) Kind.received else Kind.transmit_ready),
                    .request_id = message.request_id,
                    .block_id = message.block_id,
                    .offset = message.offset,
                };
                if (message.source != self.udp) {
                    reply.status = @backingInt(Status.access_denied);
                } else if (context.block(message)) |buffer| {
                    if (message.kind == @backingInt(Kind.receive)) {
                        self.receive(buffer);
                    } else {
                        const bytes = self.transmit(buffer) catch blk: {
                            reply.status = @backingInt(Status.connection_error);
                            break :blk 0;
                        };
                        reply.length = @intCast(bytes);
                    }
                } else {
                    reply.status = @backingInt(Status.invalid_buffer);
                }

                // The runtime reserves outgoing ring capacity before invoking
                // a handler. This reply transfers the block back to UDP.
                try context.send(reply);
            },
            @backingInt(Kind.timer) => {
                if (message.source != self.timer) return;
                switch (self.role) {
                    .client => |client| client.onTimeout() catch return,
                    .server => |server| {
                        for (server.entries.items) |entry| _ = server.tickEntry(entry);
                        server.freeDeadEntries();
                    },
                }
            },
            else => {},
        }
    }

    fn receive(self: *State, buffer: []u8) void {
        switch (self.role) {
            .client => |client| client.handleDatagram(buffer, .{
                .to = self.local,
                .from = self.remote,
                .datagram_size = buffer.len,
            }),
            .server => |server| {
                // One configured peer. Preserve an unsent version-negotiation,
                // Retry or reset packet until UDP supplies a TX buffer.
                var scratch: [1500]u8 = undefined;
                switch (server.recvDatagram(buffer, self.remote, self.local, 0, &scratch)) {
                    .send_response => |packet| if (self.control_length == 0) {
                        @memcpy(self.control_packet[0..packet.len], packet);
                        self.control_length = packet.len;
                    },
                    else => {},
                }
            },
        }
    }

    fn transmit(self: *State, buffer: []u8) !usize {
        if (self.control_length != 0) {
            const length = self.control_length;
            if (buffer.len < length) return error.BufferTooShort;
            @memcpy(buffer[0..length], self.control_packet[0..length]);
            self.control_length = 0;
            return length;
        }
        return switch (self.role) {
            .client => |client| client.send(buffer),
            .server => |server| blk: {
                for (server.entries.items) |entry| {
                    if (entry.conn.isClosed()) continue;
                    const n = try entry.conn.send(buffer);
                    if (n != 0) break :blk n;
                }
                break :blk 0;
            },
        };
    }
};

pub const Status = enum(u32) {
    ok,
    invalid_buffer,
    access_denied,
    connection_error,
};
