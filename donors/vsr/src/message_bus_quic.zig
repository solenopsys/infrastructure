//! TigerBeetle MessageBus implemented directly with next-http raw QUIC.
//! A peer uses one bidirectional QUIC stream. VSR's Header.size frames the
//! existing messages on that stream; this transport adds no envelope.
const std = @import("std");
const assert = std.debug.assert;
const vsr = @import("core.zig");
const stdx = @import("stdx");
const RingBufferType = stdx.RingBufferType;
const MessagePool = @import("message_pool.zig").MessagePool;
const Message = MessagePool.Message;
const MessageBuffer = @import("message_buffer.zig").MessageBuffer;
const Tracer = vsr.trace.Tracer;
const quic = @import("quic");
const event_loop = quic.event_loop;

pub fn MessageBusType(comptime IO: type) type {
    const SendQueue = RingBufferType(*Message, .slice);
    const ProcessID = union(vsr.ProcessType) { replica: u8, client: u128 };
    const alpn = "vsr-quic";

    return struct {
        const Self = @This();
        const Address = stdx.SocketAddress;
        const ConnectionState = enum { free, connecting, connected, terminating };

        pool: *MessagePool,
        process: ProcessID,
        id: u128,
        on_messages_callback: *const fn (*Self, *MessageBuffer) void,
        connections: []Connection,
        connections_used: u32 = 0,
        send_queue_buffer: []*Message,
        replicas: []?*Connection,
        replicas_addresses: []Address,
        accept_address: ?Address = null,
        clients: std.AutoHashMapUnmanaged(u128, *Connection) = .{},
        trace: ?*Tracer,
        quic_cert_path: []const u8,
        quic_key_path: []const u8,
        cert_pins: [1][32]u8 = undefined,
        server_handler: ServerHandler = .{ .bus = undefined },
        server: ?*QuicServer = null,
        resume_pending: bool = false,
        time: stdx.Time,
        stopping: bool = false,

        const ServerHandler = struct {
            pub const protocol: event_loop.Protocol = .webtransport;
            pub const raw_quic = true;
            bus: *Self,

            pub fn onQuicConnected(_: *@This(), _: *event_loop.Session) void {}
            pub fn onBidiStream(self: *@This(), session: *event_loop.Session, _: u64, stream_id: u64) void {
                self.bus.accept_stream(session, stream_id);
            }
            pub fn onStreamData(self: *@This(), session: *event_loop.Session, stream_id: u64, data: []const u8, fin: bool) void {
                self.bus.receive_stream(session, stream_id, data, fin);
            }
            pub fn onStreamReset(self: *@This(), session: *event_loop.Session, _: u64, stream_id: u64, _: u64) void {
                self.bus.close_server_stream(session.id(), stream_id);
            }
            pub fn onConnectionClosed(self: *@This(), session: *event_loop.Session) void {
                self.bus.close_server_session(session.id());
            }
        };

        const ClientHandler = struct {
            pub const protocol: event_loop.Protocol = .quic;
            connection: *Connection,
            pub fn onConnected(self: *@This(), session: *event_loop.ClientSession) void {
                const connection = self.connection;
                connection.stream_id = session.openStream() catch {
                    connection.state = .terminating;
                    session.closeConnection();
                    return;
                };
                connection.state = .connected;
                connection.peer = .{ .replica = connection.replica_index };
                connection.recv_buffer = MessageBuffer.init(connection.bus.pool);
                if (switch (connection.bus.process) {
                    .client => true,
                    .replica => false,
                }) {
                    connection.bus.replicas[connection.replica_index] = connection;
                }
            }
            pub fn onStreamData(self: *@This(), _: *event_loop.ClientSession, stream_id: u64, data: []const u8, fin: bool) void {
                if (stream_id != self.connection.stream_id) return;
                self.connection.bus.receive_data(self.connection, data, fin);
            }
            pub fn onPollComplete(_: *@This(), _: *event_loop.ClientSession) void {}
        };

        const QuicServer = event_loop.Server(ServerHandler);
        const QuicClient = event_loop.Client(ClientHandler);

        pub const Options = struct {
            configuration: []const Address,
            io: *IO,
            trace: ?*Tracer,
            clients_limit: ?u32 = null,
            time: stdx.Time,
            quic_cert_path: []const u8,
            quic_key_path: []const u8,
        };

        pub const Connection = struct {
            bus: *Self,
            state: ConnectionState = .free,
            peer: vsr.Peer = .unknown,
            replica_index: u8 = 0,
            session_id: u64 = 0,
            stream_id: u64 = 0,
            server_session: ?event_loop.Session = null,
            client_handler: ?ClientHandler = null,
            client: ?*QuicClient = null,
            recv_buffer: ?MessageBuffer = null,
            pending_data: std.ArrayList(u8) = .empty,
            fin_received: bool = false,
            send_queue: SendQueue,
            suspended: bool = false,
            last_received: ?stdx.Instant = null,
        };

        pub fn init(
            allocator: std.mem.Allocator,
            process_id: ProcessID,
            message_pool: *MessagePool,
            on_messages: *const fn (*Self, *MessageBuffer) void,
            options: Options,
        ) !Self {
            switch (process_id) {
                .replica => assert(options.clients_limit.? > 0),
                .client => assert(options.clients_limit == null),
            }
            const connections_max: u32 = switch (process_id) {
                .replica => @intCast(options.configuration.len - 1 + options.clients_limit.? + 1),
                .client => @intCast(options.configuration.len),
            };
            const queue_max: u32 = switch (process_id) {
                .replica => vsr.constants.connection_send_queue_max_replica,
                .client => vsr.constants.connection_send_queue_max_client,
            };
            const queue = try allocator.alloc(*Message, connections_max * queue_max);
            errdefer allocator.free(queue);
            const connections = try allocator.alloc(Connection, connections_max);
            errdefer allocator.free(connections);
            for (connections, 0..) |*conn, i| conn.* = .{
                .bus = undefined,
                .send_queue = .{ .buffer = queue[i * queue_max ..][0..queue_max] },
            };
            const replicas = try allocator.alloc(?*Connection, options.configuration.len);
            errdefer allocator.free(replicas);
            @memset(replicas, null);
            const addresses = try allocator.dupe(Address, options.configuration);
            errdefer allocator.free(addresses);
            var bus: Self = .{
                .pool = message_pool,
                .process = process_id,
                .id = switch (process_id) {
                    .replica => |i| i,
                    .client => |id| id,
                },
                .on_messages_callback = on_messages,
                .connections = connections,
                .send_queue_buffer = queue,
                .replicas = replicas,
                .replicas_addresses = addresses,
                .trace = options.trace,
                .time = options.time,
                .quic_cert_path = options.quic_cert_path,
                .quic_key_path = options.quic_key_path,
            };
            for (connections) |*conn| conn.bus = &bus;
            // Connection.bus pointers must remain valid when the returned value
            // is copied into Replica/Client storage; repair them in listen/tick.
            const cert_pem = try quic.sys.readFileAlloc(allocator, options.quic_cert_path, 64 * 1024);
            defer allocator.free(cert_pem);
            const chain = try quic.tls13.parsePemCertChain(allocator, cert_pem);
            defer {
                for (chain) |der| allocator.free(der);
                allocator.free(chain);
            }
            std.crypto.hash.sha2.Sha256.hash(chain[0], &bus.cert_pins[0], .{});
            if (std.meta.activeTag(process_id) == .replica) try bus.clients.ensureTotalCapacity(allocator, connections_max);
            return bus;
        }

        fn repairPointers(bus: *Self) void {
            for (bus.connections) |*connection| connection.bus = bus;
            bus.server_handler.bus = bus;
            for (bus.connections) |*connection| {
                if (connection.client_handler) |*handler| handler.connection = connection;
            }
        }

        pub fn listen(bus: *Self) !void {
            assert(std.meta.activeTag(bus.process) == .replica);
            bus.repairPointers();
            const address = bus.replicas_addresses[bus.process.replica];
            const host = try std.fmt.allocPrint(std.heap.page_allocator, "{f}", .{address.ip});
            defer std.heap.page_allocator.free(host);
            const handler = &bus.server_handler;
            const server = try std.heap.page_allocator.create(QuicServer);
            errdefer std.heap.page_allocator.destroy(server);
            server.* = try QuicServer.init(std.heap.page_allocator, handler, .{
                .address = host,
                .port = address.port,
                .cert_path = bus.quic_cert_path,
                .key_path = bus.quic_key_path,
                .alpn = &.{alpn},
            });
            var bound_address = address;
            bound_address.port = switch (server.local_addr.family) {
                std.posix.AF.INET => std.mem.bigToNative(
                    u16,
                    @as(*const std.posix.sockaddr.in, @ptrCast(@alignCast(&server.local_addr))).port,
                ),
                std.posix.AF.INET6 => std.mem.bigToNative(
                    u16,
                    @as(*const std.posix.sockaddr.in6, @ptrCast(@alignCast(&server.local_addr))).port,
                ),
                else => unreachable,
            };
            bus.accept_address = bound_address;
            bus.server = server;
        }

        pub fn listenAddress(bus: *const Self) Address {
            return bus.accept_address orelse unreachable;
        }

        pub fn tick(bus: *Self) void {
            assert(std.meta.activeTag(bus.process) == .replica);
            bus.repairPointers();
            if (bus.server) |server| server.tick() catch |err| std.log.warn("VSR QUIC listener: {s}", .{@errorName(err)});
            bus.tick_clients();
            bus.drain_send_queues();
            bus.consume_suspended();
        }

        pub fn tick_client(bus: *Self) void {
            assert(std.meta.activeTag(bus.process) == .client);
            bus.repairPointers();
            bus.tick_clients();
            bus.drain_send_queues();
            bus.consume_suspended();
        }

        fn tick_clients(bus: *Self) void {
            const first: usize = if (std.meta.activeTag(bus.process) == .replica) bus.process.replica + 1 else 0;
            if (!bus.stopping) {
                for (bus.replicas[first..], first..) |maybe_connection, i| {
                    if (maybe_connection == null) bus.connect(@intCast(i)) catch |err| {
                        std.log.debug("VSR QUIC connect replica={d}: {s}", .{ i, @errorName(err) });
                    };
                }
            }
            for (bus.connections) |*connection| {
                // A restarted replica cannot acknowledge the old QUIC
                // connection. VSR sends periodic pings even without writes;
                // reconnect instead of waiting for the transport's long idle
                // timeout while recovery traffic keeps its send queue active.
                if (bus.process == .replica and connection.peer == .replica and
                    (connection.state == .connected or connection.state == .connecting))
                {
                    if (connection.last_received) |received| {
                        if (received.elapsed(bus.time.monotonic()).ns > 10 * std.time.ns_per_s)
                            bus.terminate(connection);
                    }
                }
                if (connection.client) |client| {
                    client.tick() catch |err| std.log.debug("VSR QUIC client tick: {s}", .{@errorName(err)});
                    if (client.conn.isClosed()) {
                        if (connection.state != .terminating) connection.state = .terminating;
                        // The first stop starts the QUIC close handshake. Once
                        // it finishes, stop its own loop and let normal ticks
                        // drain the pending cancellation completions.
                        client.stop();
                    }
                    if (connection.state == .terminating and client.isStopped()) bus.release_connection(connection);
                } else if (connection.state == .terminating) {
                    // Resetting a local server stream does not necessarily
                    // produce an onStreamReset callback. Release it here after
                    // all server callbacks have returned.
                    bus.release_connection(connection);
                }
            }
        }

        fn connect(bus: *Self, replica: u8) !void {
            const connection = bus.reserve_connection() orelse return error.ConnectionLimit;
            errdefer bus.release_connection(connection);
            const address = bus.replicas_addresses[replica];
            const host = try std.fmt.allocPrint(std.heap.page_allocator, "{f}", .{address.ip});
            defer std.heap.page_allocator.free(host);
            connection.client_handler = .{ .connection = connection };
            const client = try std.heap.page_allocator.create(QuicClient);
            errdefer std.heap.page_allocator.destroy(client);
            client.* = try QuicClient.init(std.heap.page_allocator, &connection.client_handler.?, .{
                .address = host,
                .port = address.port,
                .server_name = "vsr-quic",
                .alpn = alpn,
                .ca = .{ .pinned_hashes = &bus.cert_pins },
            });
            connection.client = client;
            connection.replica_index = replica;
            connection.peer = .{ .replica = replica };
            connection.state = .connecting;
            bus.replicas[replica] = connection;
        }

        fn reserve_connection(bus: *Self) ?*Connection {
            for (bus.connections) |*connection| if (connection.state == .free) {
                connection.state = .connecting;
                connection.bus = bus;
                connection.last_received = bus.time.monotonic();
                connection.fin_received = false;
                bus.connections_used += 1;
                return connection;
            };
            return null;
        }

        fn accept_stream(bus: *Self, session: *event_loop.Session, stream_id: u64) void {
            const connection = bus.reserve_connection() orelse {
                session.resetQuicStream(stream_id, 1);
                return;
            };
            connection.state = .connected;
            connection.session_id = session.id();
            connection.stream_id = stream_id;
            connection.server_session = session.*;
            connection.recv_buffer = MessageBuffer.init(bus.pool);
        }

        fn receive_stream(bus: *Self, session: *event_loop.Session, stream_id: u64, data: []const u8, fin: bool) void {
            const connection = bus.find_server_stream(session.id(), stream_id) orelse blk: {
                // Raw QUIC dispatches readable stream data directly. It does
                // not emit WebTransport's bidi_stream event, so register the
                // peer connection lazily on its first data callback.
                bus.accept_stream(session, stream_id);
                break :blk bus.find_server_stream(session.id(), stream_id) orelse return;
            };
            bus.receive_data(connection, data, fin);
        }

        fn receive_data(bus: *Self, connection: *Connection, data: []const u8, fin: bool) void {
            connection.last_received = bus.time.monotonic();
            connection.fin_received = connection.fin_received or fin;
            connection.pending_data.appendSlice(std.heap.page_allocator, data) catch {
                bus.terminate(connection);
                return;
            };
            bus.process_pending(connection);
        }

        fn process_pending(bus: *Self, connection: *Connection) void {
            var offset: usize = 0;
            while (offset < connection.pending_data.items.len and connection.state == .connected and !connection.suspended) {
                const buffer = &connection.recv_buffer.?;
                const dst = buffer.recv_slice();
                if (dst.len == 0) {
                    bus.consume_buffer(connection);
                    if (connection.suspended or buffer.recv_slice().len == 0) break;
                    continue;
                }
                const count = @min(dst.len, connection.pending_data.items.len - offset);
                @memcpy(dst[0..count], connection.pending_data.items[offset..][0..count]);
                offset += count;
                bus.recv_buffer_advance(connection, @intCast(count));
                bus.consume_buffer(connection);
            }
            if (offset > 0) {
                const remaining = connection.pending_data.items.len - offset;
                std.mem.copyForwards(u8, connection.pending_data.items[0..remaining], connection.pending_data.items[offset..]);
                connection.pending_data.items.len = remaining;
            }
            if (connection.suspended) {
                bus.pause_stream(connection);
            } else if (connection.pending_data.items.len == 0) {
                bus.resume_stream(connection);
                if (connection.fin_received) bus.terminate(connection);
            }
        }

        fn pause_stream(_: *Self, connection: *Connection) void {
            if (connection.client) |client| {
                var session = client.clientSession();
                session.pauseQuicStream(connection.stream_id) catch {};
            } else if (connection.server_session) |*session| {
                session.pauseQuicStream(connection.stream_id) catch {};
            }
        }

        fn resume_stream(_: *Self, connection: *Connection) void {
            if (connection.client) |client| {
                var session = client.clientSession();
                session.resumeQuicStream(connection.stream_id);
            } else if (connection.server_session) |*session| {
                session.resumeQuicStream(connection.stream_id);
            }
        }

        fn recv_buffer_advance(bus: *Self, connection: *Connection, bytes: u32) void {
            connection.recv_buffer.?.recv_advance(bytes);
            if (std.meta.activeTag(bus.process) == .replica) {
                while (connection.recv_buffer.?.next_header()) |header| {
                    if (bus.recv_update_peer(connection, header.peer_type())) {
                        connection.recv_buffer.?.suspend_message(&header);
                    } else {
                        connection.recv_buffer.?.invalidate(.misdirected);
                        return;
                    }
                }
            } else assert(connection.peer == .replica);
        }

        fn recv_update_peer(bus: *Self, connection: *Connection, peer: vsr.Peer) bool {
            switch (vsr.Peer.transition(connection.peer, peer)) {
                .retain => return true,
                .reject => return false,
                .update => {},
            }
            switch (peer) {
                .replica => |index| {
                    if (index >= bus.replicas.len) return false;
                    if (connection.peer != .unknown and connection.peer != .client_likely) return false;
                    if (bus.replicas[index]) |old| if (old != connection) bus.terminate(old);
                    bus.replicas[index] = connection;
                },
                .client => |id| {
                    if (id == 0) return false;
                    if (bus.clients.get(id)) |old| {
                        if (old != connection) bus.terminate(old);
                    }
                    const result = bus.clients.getOrPutAssumeCapacity(id);
                    result.value_ptr.* = connection;
                },
                .client_likely => |id| {
                    if (id == 0) return false;
                    const result = bus.clients.getOrPutAssumeCapacity(id);
                    if (!result.found_existing) result.value_ptr.* = connection;
                },
                .unknown => {},
            }
            connection.peer = peer;
            return true;
        }

        fn consume_buffer(bus: *Self, connection: *Connection) void {
            const buffer = &connection.recv_buffer.?;
            if (buffer.has_message()) bus.on_messages_callback(bus, buffer);
            if (buffer.invalid != null) {
                bus.terminate(connection);
            } else if (buffer.has_message()) {
                connection.suspended = true;
            }
        }

        fn consume_suspended(bus: *Self) void {
            if (!bus.resume_pending) return;
            bus.resume_pending = false;
            for (bus.connections) |*connection| if (connection.suspended and connection.recv_buffer != null) {
                connection.suspended = false;
                bus.consume_buffer(connection);
                if (!connection.suspended) bus.process_pending(connection);
            };
        }

        fn drain_send_queues(bus: *Self) void {
            for (bus.connections) |*connection| {
                if (connection.state != .connected) continue;
                while (connection.send_queue.head()) |message| {
                    const result = if (connection.client) |client| blk: {
                        var session = client.clientSession();
                        break :blk session.writeStream(connection.stream_id, message.buffer[0..message.header.size]);
                    } else if (connection.server_session) |*session| session.writeStream(connection.stream_id, message.buffer[0..message.header.size]) else error.StreamNotFound;
                    result catch break;
                    _ = connection.send_queue.pop();
                    bus.unref(message);
                }
            }
        }

        pub fn send_message_to_replica(bus: *Self, replica: u8, message: *Message) void {
            if (std.meta.activeTag(bus.process) == .replica) assert(replica != bus.process.replica);
            if (replica >= bus.replicas.len) return;
            const connection = bus.replicas[replica] orelse return;
            bus.queue_message(connection, message);
        }

        pub fn send_message_to_client(bus: *Self, client_id: u128, message: *Message) void {
            if (bus.clients.get(client_id)) |connection| bus.queue_message(connection, message);
        }

        fn queue_message(bus: *Self, connection: *Connection, message: *Message) void {
            _ = bus;
            if (connection.send_queue.full()) return;
            connection.send_queue.push_assume_capacity(message.ref());
        }

        fn find_server_stream(bus: *Self, session_id: u64, stream_id: u64) ?*Connection {
            for (bus.connections) |*connection| {
                if (connection.client == null and connection.state != .free and
                    connection.session_id == session_id and connection.stream_id == stream_id) return connection;
            }
            return null;
        }

        fn close_server_stream(bus: *Self, session_id: u64, stream_id: u64) void {
            if (bus.find_server_stream(session_id, stream_id)) |connection| bus.release_connection(connection);
        }

        fn close_server_session(bus: *Self, session_id: u64) void {
            for (bus.connections) |*connection| {
                if (connection.client == null and connection.state != .free and connection.session_id == session_id)
                    bus.release_connection(connection);
            }
        }

        fn terminate(bus: *Self, connection: *Connection) void {
            if (connection.state == .free or connection.state == .terminating) return;
            connection.state = .terminating;
            // Allow a replacement connection while the old QUIC session drains.
            switch (connection.peer) {
                .replica => |index| {
                    if (bus.replicas[index] == connection) bus.replicas[index] = null;
                },
                .client, .client_likely => |id| {
                    if (bus.clients.get(id) == connection) _ = bus.clients.remove(id);
                },
                .unknown => {},
            }
            if (connection.client) |client| {
                var session = client.clientSession();
                session.closeQuicStream(connection.stream_id);
                client.stop();
            } else if (connection.server_session) |*session| {
                session.resetQuicStream(connection.stream_id, 1);
            }
        }

        fn release_connection(bus: *Self, connection: *Connection) void {
            if (connection.state == .free) return;
            if (connection.recv_buffer) |*buffer| buffer.deinit(bus.pool);
            connection.recv_buffer = null;
            connection.pending_data.deinit(std.heap.page_allocator);
            connection.pending_data = .empty;
            while (connection.send_queue.pop()) |message| bus.unref(message);
            switch (connection.peer) {
                .replica => |i| {
                    if (bus.replicas[i] == connection) bus.replicas[i] = null;
                },
                .client, .client_likely => |id| {
                    if (bus.clients.get(id) == connection) _ = bus.clients.remove(id);
                },
                .unknown => {},
            }
            if (connection.client) |client| {
                client.deinit();
                std.heap.page_allocator.destroy(client);
            }
            connection.client = null;
            connection.client_handler = null;
            connection.server_session = null;
            connection.peer = .unknown;
            connection.state = .free;
            connection.suspended = false;
            bus.connections_used -= 1;
        }

        pub fn get_message(bus: *Self, comptime command: ?vsr.Command) MessagePool.GetMessageType(command) {
            return bus.pool.get_message(command);
        }
        pub fn unref(bus: *Self, message: anytype) void {
            bus.pool.unref(message);
        }
        pub fn resume_needed(bus: *Self) bool {
            for (bus.connections) |connection| if (connection.suspended) return true;
            return false;
        }
        pub fn resume_receive(bus: *Self) void {
            bus.resume_pending = true;
        }
        pub fn trace_gauge(bus: *Self) void {
            if (bus.trace) |trace| trace.gauge(.message_bus_connections_max, bus.connections.len);
        }

        pub fn shutdown(bus: *Self) void {
            bus.stopping = true;
            if (bus.server) |server| server.stop();
            for (bus.connections) |*connection| bus.terminate(connection);
        }
        pub fn shutdown_complete(bus: *const Self) bool {
            if (bus.connections_used != 0) return false;
            if (bus.server) |server| return server.isStopped();
            return true;
        }
        pub fn deinit(bus: *Self, allocator: std.mem.Allocator) void {
            for (bus.connections) |*connection| if (connection.state != .free) bus.release_connection(connection);
            if (bus.server) |server| {
                server.deinit();
                std.heap.page_allocator.destroy(server);
            }
            bus.clients.deinit(allocator);
            allocator.free(bus.replicas_addresses);
            allocator.free(bus.replicas);
            allocator.free(bus.connections);
            allocator.free(bus.send_queue_buffer);
            bus.* = undefined;
        }
    };
}
