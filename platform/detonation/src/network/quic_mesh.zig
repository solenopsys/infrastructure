//! Detonation WT ingress and peer mesh. The network boundary is UDP datagrams
//! in shared blocks. QUIC state and TLS remain inside each peer routine.
const std = @import("std");
const rt = @import("rutineset");
const net = @import("net_abi");
const ipc = @import("ipc_abi");
const quic = @import("quic-routine");
const wt = @import("wt-core");
const hw_http = @import("http/hw_http_state.zig");
const tcp = @import("tcp-service");
const gates = @import("gates.zig");
const http_app = @import("http/http_app.zig");
const http1_gateway = @import("http/http1_gateway.zig");
const GuestHeap = @import("guest-heap").GuestHeap;
const cluster = @import("cluster-guest");
const certificates = @import("certificates.zig");
var issuance = certificates.Workflow{};
const ingress = @import("ingress.zig");
var external_calls = ingress.Ingress{};
const contour = @import("membrane-contour");
const storage = @import("revolution-abi").storage;
const SectorDevice = storage.SectorDevice;
pub const block_layout: storage.BlockLayout = if (cluster.enabled) cluster.block_layout else undefined;

pub const enabled = true;
pub const needs_disk = cluster.enabled;
pub const completion_marker = "[microcore] QUIC MESH PASS node=";

pub fn accepts(config: *const [48]u8) bool {
    const mode = config[0..8];
    if (std.mem.eql(u8, mode, "QMSH0001") or std.mem.eql(u8, mode, "MEMB0001")) return true;
    return cluster.enabled and (std.mem.eql(u8, mode, "PTAH0001") or
        std.mem.eql(u8, mode, "MGMT0001") or std.mem.eql(u8, mode, "MGMTEST1") or
        std.mem.eql(u8, mode, "NODE0001") or std.mem.eql(u8, mode, "EBSNODE1") or
        std.mem.eql(u8, mode, "NODEHTTP"));
}

const port: u16 = 4433;
const udp_endpoint = 1;
const replica_endpoint: rt.Endpoint = 10;
const ptah_endpoint: rt.Endpoint = 11;
const gates_endpoint: rt.Endpoint = 12;
const mosaic_endpoint: rt.Endpoint = 25;
const management_peer = 254;
const management_source_port: u16 = 4435;
const gates_rx_block = 50;
const gates_tx_block = 51;
var gate: gates.Gateway = undefined;
var http_engine: http_app.Engine = undefined;
var http1: http1_gateway.Server = undefined;
var ext_mac: [6]u8 = .{ 0x52, 0x54, 0x00, 0x44, 0x54, management_peer };
var ext_ip: [4]u8 = .{ 10, 44, 0, management_peer };
var ext_local_ip: [4]u8 = .{ 10, 44, 0, 1 };
var gate_enabled = false;
var http_enabled = false;
var http_ready = false;
var http_state: hw_http.State = undefined;
var contour_mode = false;
var contour_done = false;
var contour_reported = false;
var contour_user: contour.UserNode = undefined;
var contour_gate: contour.GateNode = undefined;
var contour_exp: contour.ExpansionNode = undefined;
// A single stream read can contain worker, certificate and HTTP replies.
var contour_rx: [net.mesh_nodes][3 * contour.max_frame_size]u8 = undefined;
var contour_rx_len: [net.mesh_nodes]usize = @splat(0);
var contour_tx_buf: [contour.max_frame_size]u8 = undefined;
var contour_gate_to_exp_buf: [contour.max_frame_size]u8 = undefined;
var contour_gate_to_exp_len: usize = 0;
var contour_gate_to_user_buf: [contour.max_frame_size]u8 = undefined;
var contour_gate_to_user_len: usize = 0;
var cpu_count: u8 = 0;
var gate_routines: [1]rt.Routine = undefined;
const max_datagram = 8 * storage.kib;
const header_len = 42;
const payload = "detonation-quic-mesh";

var random: std.Random.ChaCha = undefined;
var epoch_seconds: i64 = 0;
var started_ns: i64 = 0;
var bus: *net.NetworkBus = undefined;
const mesh_heap_bytes: usize = 16 * storage.max_block_size;
var memory: [mesh_heap_bytes]u8 align(16) = undefined;
var arena: GuestHeap = undefined;
var runtime: rt.Runtime = .{};
var local: u8 = 0;
var member_count: u8 = net.mesh_nodes;
var peers: [net.mesh_nodes]Peer = undefined;
var next_poll: i64 = 0;
var routines: [net.mesh_nodes]rt.Routine = undefined;
var sets: [if (cluster.enabled) 5 else 1]rt.RutineSet = undefined;
const mosaic_routines = [_]rt.Routine{.{ .endpoint = mosaic_endpoint, .handle = mosaicHandler }};
var mosaic_rpc = MosaicRequest{};
const MosaicRequest = struct {
    id: ?u64 = null,
    method: [16]u8 = undefined,
    method_len: usize = 0,
    body: []u8 = &.{},
    body_len: usize = 0,
    output: []u8 = &.{},
    output_len: usize = 0,
    result: ?[]const u8 = null,
};
const replica_routines = [_]rt.Routine{.{ .endpoint = replica_endpoint, .handle = replicaHandler }};
var credentials: wt.tls_test_certs.TestCerts = undefined;
var pins: [1][32]u8 = undefined;
const alpn = [_][]const u8{"detonation-mesh"};
// WT may extend its idle deadline while probing outstanding stream data.
// The cluster mesh reconnects independently when a peer stops replying.
const mesh_peer_silence_ns = 6 * std.time.ns_per_s;
const connection_config: quic.ClientConfig = if (cluster.enabled)
    .{ .disable_pmtud = true, .max_idle_timeout = 2400, .keep_alive_period = 300 }
else
    .{ .disable_pmtud = true };

const ClusterKind = enum(u16) {
    to_replica = 0x7200,
    to_peer,
    inbound_released,
    outbound_released,
    tick,
};
const Direction = enum(u32) { inbound, outbound };

const Application = if (cluster.enabled) struct {
    const slots = 8;
    const shared_count = 4;
    const Shared = struct { bytes: [cluster.wire_limit]u8 = undefined, busy: bool = false };
    const Packet = struct { len: usize, data: [4 + cluster.wire_limit]u8 };
    inbound_blocks: [shared_count]Shared = @splat(.{}),
    outbound_blocks: [shared_count]Shared = @splat(.{}),
    outbound: [slots]Packet = undefined,
    first: usize = 0,
    count: usize = 0,
    rx: [4 + cluster.wire_limit]u8 = undefined,
    received: usize = 0,

    fn enqueue(self: *@This(), channel: u2, bytes: []const u8) void {
        if (bytes.len > cluster.wire_limit or self.count == slots) return;
        const packet = &self.outbound[(self.first + self.count) % slots];
        packet.len = 4 + bytes.len;
        const flags = @as(u32, channel) << 30;
        std.mem.writeInt(u32, packet.data[0..4], @as(u32, @intCast(bytes.len)) | flags, .little);
        @memcpy(packet.data[4..packet.len], bytes);
        self.count += 1;
    }

    fn blockId(peer: u8, direction: Direction, slot: usize) u32 {
        return 64 + (@as(u32, peer) - 1) * (2 * shared_count) + @backingInt(direction) * shared_count + @as(u32, @intCast(slot));
    }

    fn shared(self: *@This(), direction: Direction) *[shared_count]Shared {
        return switch (direction) {
            .inbound => &self.inbound_blocks,
            .outbound => &self.outbound_blocks,
        };
    }

    fn transfer(self: *@This(), context: rt.Context, peer: u8, direction: Direction, channel: u2, bytes: []const u8) void {
        if (bytes.len > cluster.wire_limit) return;
        const buffers = self.shared(direction);
        for (buffers, 0..) |*buffer, slot| {
            if (buffer.busy) continue;
            @memcpy(buffer.bytes[0..bytes.len], bytes);
            const inbound = if (channel == 3 and bytes.len > 0 and bytes[0] != 0) mosaic_endpoint else replica_endpoint;
            context.send(.{
                .target = if (direction == .inbound) inbound else udp_endpoint + @as(rt.Endpoint, peer),
                .kind = @backingInt(if (direction == .inbound) ClusterKind.to_replica else ClusterKind.to_peer),
                .block_id = blockId(peer, direction, slot),
                .length = @intCast(bytes.len),
                .aux = channel,
            }) catch return;
            buffer.busy = true;
            return;
        }
    }

    fn release(self: *@This(), peer: u8, direction: Direction, id: u32) rt.Error!void {
        const first_id = blockId(peer, direction, 0);
        if (id < first_id or id - first_id >= shared_count) {
            std.log.err("VSR buffer release invalid peer={} direction={s} id={} first={}", .{ peer, @tagName(direction), id, first_id });
            return error.InvalidConfiguration;
        }
        const buffer = &self.shared(direction)[id - first_id];
        if (!buffer.busy) {
            std.log.err("VSR buffer released twice peer={} direction={s} id={}", .{ peer, @tagName(direction), id });
            return error.InvalidConfiguration;
        }
        buffer.busy = false;
    }

    fn receive(self: *@This(), context: rt.Context, peer: u8, bytes: []const u8) rt.Error!void {
        var rest = bytes;
        while (rest.len != 0) {
            const has_header = self.received >= 4;
            const header = if (has_header) std.mem.readInt(u32, self.rx[0..4], .little) else 0;
            const size = header & 0x3fff_ffff;
            if (size > cluster.wire_limit) return error.InvalidConfiguration;
            const count = @min(4 + size - self.received, rest.len);
            @memcpy(self.rx[self.received..][0..count], rest[0..count]);
            self.received += count;
            rest = rest[count..];
            if (self.received < 4) continue;
            const frame = std.mem.readInt(u32, self.rx[0..4], .little);
            const len = frame & 0x3fff_ffff;
            if (len > cluster.wire_limit) return error.InvalidConfiguration;
            if (self.received == 4 + len) {
                if (len != 0) self.transfer(context, peer, .inbound, @intCast(frame >> 30), self.rx[4..][0..len]);
                self.received = 0;
            }
        }
    }
} else void;

export fn wt_monotonic_ns() i64 {
    return @intCast(@as(u128, bus.clock_ticks) * std.time.ns_per_s / bus.ticks_per_second);
}

export fn wt_realtime_seconds() i64 {
    return epoch_seconds + @divTrunc(wt_monotonic_ns() - started_ns, std.time.ns_per_s);
}

export fn wt_random_bytes(bytes: [*]u8, len: usize) void {
    random.fill(bytes[0..len]);
}

const Peer = struct {
    id: u8,
    protocol: quic.State,
    receive_buffer: [max_datagram]u8 = undefined,
    transmit_buffer: [max_datagram]u8 = undefined,
    tx_in_use: bool = false,
    rx_in_use: bool = false,
    stream_id: ?u64 = null,
    read: usize = 0,
    answered: bool = false,
    application: Application = if (cluster.enabled) .{} else {},
    reconnect_after: i64 = 0,
    server_entry_id: ?u64 = null,

    fn endpoint(self: *const Peer) rt.Endpoint {
        return udp_endpoint + @as(rt.Endpoint, self.id);
    }

    fn rxBlock(self: *const Peer) u32 {
        return self.id;
    }

    fn txBlock(self: *const Peer) u32 {
        return self.id + @as(u32, net.mesh_nodes);
    }

    fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
        const self = context.data(Peer);
        if (cluster.enabled and message.source == mosaic_endpoint and message.kind == @backingInt(ClusterKind.inbound_released))
            return self.application.release(self.id, .inbound, message.block_id);
        if (cluster.enabled and message.source == replica_endpoint) {
            switch (message.kind) {
                @backingInt(ClusterKind.to_peer) => {
                    const data = context.block(message) orelse return error.InvalidConfiguration;
                    self.application.enqueue(@intCast(message.aux), data);
                    try context.send(.{
                        .target = replica_endpoint,
                        .kind = @backingInt(ClusterKind.outbound_released),
                        .block_id = message.block_id,
                    });
                    return self.forward(context);
                },
                @backingInt(ClusterKind.inbound_released) => return self.application.release(self.id, .inbound, message.block_id),
                else => return error.InvalidConfiguration,
            }
        }
        var descriptor = context.routine.*;
        descriptor.user_data = &self.protocol;
        try quic.State.handle(.{ .runtime = context.runtime, .routine = &descriptor }, message);
        if (cluster.enabled) {
            try self.forward(context);
        } else if (contour_mode) {
            try self.stepContour();
        } else {
            try self.probe();
        }
    }

    fn stale(connection: *const quic.Connection, now: i64) bool {
        return connection.isEstablished() and now -| connection.last_packet_received_time >= mesh_peer_silence_ns;
    }

    fn forward(self: *Peer, context: rt.Context) rt.Error!void {
        const now = wt_monotonic_ns();
        const connection = switch (self.protocol.role) {
            .client => |connection| blk: {
                if (connection.isClosed() or stale(connection, now)) {
                    if (now >= self.reconnect_after) {
                        const allocator = connection.allocator;
                        connection.deinit();
                        connect(self, connection, allocator) catch return error.Unsupported;
                        self.stream_id = null;
                        self.application.received = 0;
                        self.reconnect_after = now + std.time.ns_per_s;
                    }
                    return;
                }
                break :blk connection;
            },
            .server => |server| blk: {
                if (server.entries.items.len == 0) return;
                const entry = server.entries.items[0];
                if (stale(entry.conn, now)) {
                    server.removeConnection(entry);
                    return;
                }
                if (self.server_entry_id != entry.id) {
                    self.server_entry_id = entry.id;
                    self.application.received = 0;
                }
                break :blk entry.conn;
            },
        };
        if (!connection.isEstablished()) return;
        if (self.protocol.role == .client and self.stream_id == null) {
            const stream = connection.openStream() catch return error.Unsupported;
            stream.send.writeData(&.{ 0, 0, 0, 0 }) catch return error.Unsupported;
            self.stream_id = stream.stream_id;
        }
        const stream = connection.streams.getStream(self.stream_id orelse 0) orelse return;
        while (stream.recv.read()) |bytes| {
            defer connection.allocator.free(bytes);
            try self.application.receive(context, self.id, bytes);
        }
        while (self.application.count != 0) {
            const packet = &self.application.outbound[self.application.first];
            stream.send.writeData(packet.data[0..packet.len]) catch return;
            self.application.first = (self.application.first + 1) % Application.slots;
            self.application.count -= 1;
        }
    }

    fn probe(self: *Peer) rt.Error!void {
        const connection = switch (self.protocol.role) {
            .client => |client| client,
            .server => |server| if (server.entries.items.len != 0) server.entries.items[0].conn else return,
        };
        if (!connection.isEstablished()) return;
        if (self.protocol.role == .client and self.stream_id == null) {
            const stream = connection.openStream() catch return error.Unsupported;
            stream.send.writeData(payload) catch return error.Unsupported;
            self.stream_id = stream.stream_id;
        }
        // An empty client connection starts with bidirectional stream 0.
        const stream = connection.streams.getStream(self.stream_id orelse 0) orelse return;
        while (stream.recv.read()) |bytes| {
            defer connection.allocator.free(bytes);
            if (bytes.len > payload.len - self.read or
                !std.mem.eql(u8, bytes, payload[self.read..][0..bytes.len])) return error.InvalidConfiguration;
            self.read += bytes.len;
        }
        if (self.read == payload.len and self.protocol.role == .server and !self.answered) {
            stream.send.writeData(payload) catch return error.Unsupported;
            self.answered = true;
        }
    }

    fn stepContour(self: *Peer) rt.Error!void {
        const connection = switch (self.protocol.role) {
            .client => |client| client,
            .server => |server| if (server.entries.items.len != 0) server.entries.items[0].conn else return,
        };
        if (!connection.isEstablished()) return;
        if (self.protocol.role == .client and self.stream_id == null) {
            const stream = connection.openStream() catch return error.Unsupported;
            self.stream_id = stream.stream_id;
        }
        const stream = connection.streams.getStream(self.stream_id orelse 0) orelse return;
        const idx = self.id - 1;

        // Drain incoming QUIC stream bytes into per-peer reassembly buffer.
        while (stream.recv.read()) |bytes| {
            defer connection.allocator.free(bytes);
            if (bytes.len > contour_rx[idx].len - contour_rx_len[idx]) return error.InvalidConfiguration;
            @memcpy(contour_rx[idx][contour_rx_len[idx]..][0..bytes.len], bytes);
            contour_rx_len[idx] += bytes.len;
        }

        // VM 1 (User Node) <-> Peer 2 (Membrane Gate)
        if (local == 1 and self.id == 2) {
            while (contour.decodeFrame(contour_rx[idx][0..contour_rx_len[idx]]) catch return error.InvalidConfiguration) |dec| {
                contour_user.onReply(dec) catch return error.InvalidConfiguration;
                const rem = contour_rx_len[idx] - dec.consumed;
                if (rem != 0) std.mem.copyForwards(u8, contour_rx[idx][0..rem], contour_rx[idx][dec.consumed..contour_rx_len[idx]]);
                contour_rx_len[idx] = rem;
            }
            if (contour_user.nextOutbound(&contour_tx_buf) catch return error.InvalidConfiguration) |n| {
                stream.send.writeData(contour_tx_buf[0..n]) catch return error.Unsupported;
            }
            if (contour_user.isDone() and !contour_reported) {
                contour_reported = true;
                contour_done = true;
                std.log.warn("[detonation] USER NODE CONTOUR PASS donor={d}.{d}.{d}.{d}:{d} sha256=ok", .{
                    contour_user.donor_ip[0], contour_user.donor_ip[1], contour_user.donor_ip[2], contour_user.donor_ip[3], contour_user.donor_port,
                });
            }
        }
        // VM 2 (Membrane Gate): Peer 1 = User Node, Peer 3 = Expansion Citadel
        else if (local == 2 and self.id == 1) {
            if (contour_gate_to_user_len != 0) {
                stream.send.writeData(contour_gate_to_user_buf[0..contour_gate_to_user_len]) catch return error.Unsupported;
                contour_gate_to_user_len = 0;
            }
            while (contour.decodeFrame(contour_rx[idx][0..contour_rx_len[idx]]) catch return error.InvalidConfiguration) |dec| {
                const action = contour_gate.onUserFrame(dec, &contour_tx_buf, @intCast(@divTrunc(wt_monotonic_ns(), std.time.ns_per_ms))) catch return error.InvalidConfiguration;
                switch (action) {
                    .reply_to_user => |n| stream.send.writeData(contour_tx_buf[0..n]) catch return error.Unsupported,
                    .forward_to_expansion => |n| {
                        @memcpy(contour_gate_to_exp_buf[0..n], contour_tx_buf[0..n]);
                        contour_gate_to_exp_len = n;
                    },
                    .none => {},
                }
                const rem = contour_rx_len[idx] - dec.consumed;
                if (rem != 0) std.mem.copyForwards(u8, contour_rx[idx][0..rem], contour_rx[idx][dec.consumed..contour_rx_len[idx]]);
                contour_rx_len[idx] = rem;
            }
            if (!contour_reported and contour_gate.denied_auth == 1 and contour_gate.cache_hits == 1 and contour_gate.citadel_forwards == 4) {
                contour_reported = true;
                std.log.warn("[membrane] GATE PASS denied_auth={d} cache_hits={d} citadel_forwards={d}", .{
                    contour_gate.denied_auth, contour_gate.cache_hits, contour_gate.citadel_forwards,
                });
            }
        } else if (local == 2 and self.id == 3) {
            if (contour_gate_to_exp_len != 0) {
                stream.send.writeData(contour_gate_to_exp_buf[0..contour_gate_to_exp_len]) catch return error.Unsupported;
                contour_gate_to_exp_len = 0;
            }
            if (issuance.outbound(nowMillis())) |request| {
                stream.send.writeData(request) catch return error.Unsupported;
            }
            if (external_calls.queued != 0) {
                stream.send.writeData(external_calls.outbound[0..external_calls.queued]) catch return error.Unsupported;
                external_calls.queued = 0;
            }
            while (contour.decodeFrame(contour_rx[idx][0..contour_rx_len[idx]]) catch return error.InvalidConfiguration) |dec| {
                if (dec.frame.req_id & ingress.external != 0) {
                    external_calls.receive(dec);
                } else if (dec.frame.req_id & certificates.request_bit != 0) {
                    issuance.receive(dec);
                    if (issuance.phase == .failed)
                        std.log.err("Gate certificate backend rejected request {d}: {s}", .{ dec.frame.req_id, @tagName(dec.frame.status) });
                } else {
                    contour_gate_to_user_len = contour_gate.onExpansionReply(dec, &contour_gate_to_user_buf) catch return error.InvalidConfiguration;
                }
                const rem = contour_rx_len[idx] - dec.consumed;
                if (rem != 0) std.mem.copyForwards(u8, contour_rx[idx][0..rem], contour_rx[idx][dec.consumed..contour_rx_len[idx]]);
                contour_rx_len[idx] = rem;
            }
        }
        // VM 3 (Expansion Citadel) <-> Peer 2 (Membrane Gate)
        else if (local == 3 and self.id == 2) {
            while (contour.decodeFrame(contour_rx[idx][0..contour_rx_len[idx]]) catch return error.InvalidConfiguration) |dec| {
                const n = contour_exp.onGateFrame(dec, &contour_tx_buf) catch return error.InvalidConfiguration;
                stream.send.writeData(contour_tx_buf[0..n]) catch return error.Unsupported;
                const rem = contour_rx_len[idx] - dec.consumed;
                if (rem != 0) std.mem.copyForwards(u8, contour_rx[idx][0..rem], contour_rx[idx][dec.consumed..contour_rx_len[idx]]);
                contour_rx_len[idx] = rem;
            }
            if (!contour_reported and contour_exp.clusters_registered == 1 and contour_exp.blocks_announced == 1 and contour_exp.locates_served == 1) {
                contour_reported = true;
                std.log.warn("[expansion] CITADEL PASS clusters={d} blocks={d} locates={d}", .{
                    contour_exp.clusters_registered, contour_exp.blocks_announced, contour_exp.locates_served,
                });
            }
        }
    }
};

fn connect(peer: *Peer, client: *quic.Connection, allocator: std.mem.Allocator) !void {
    try quic.connectInto(client, allocator, "localhost", connection_config, .{
        .cert_chain_der = &.{},
        .private_key_bytes = &.{},
        .alpn = &alpn,
        .server_name = "localhost",
        .cert_hashes = &pins,
    }, null);
    client.paths[0].local_addr = peer.protocol.local;
    client.paths[0].peer_addr = peer.protocol.remote;
}

fn sendWire(index: u8, channel: u2, bytes: []const u8) void {
    if (index < member_count and index + 1 != local)
        peers[index].application.transfer(replicaContext(), index + 1, .outbound, channel, bytes);
}

fn replicaContext() rt.Context {
    return .{ .runtime = &runtime, .routine = &replica_routines[0] };
}

fn replicaHandler(context: rt.Context, message: rt.Message) rt.Error!void {
    if (!cluster.enabled) return;
    if (message.flags & rt.delivery_error != 0) {
        std.log.err("VSR message delivery failed source={} kind={} status={}", .{ message.source, message.kind, message.status });
        return error.InvalidConfiguration;
    }
    if (message.source == udp_endpoint and message.kind == @backingInt(ClusterKind.tick)) {
        var connected: u8 = 0;
        for (1..@as(usize, member_count) + 1) |peer_id| {
            if (peer_id == local) continue;
            const peer = &peers[peer_id - 1];
            const ready = switch (peer.protocol.role) {
                .client => |connection| connection.isEstablished(),
                .server => |server| server.entries.items.len != 0 and server.entries.items[0].conn.isEstablished(),
            };
            if (ready) connected += 1;
        }
        cluster.setNetworkReady(connected >= member_count / 2);
        cluster.tick(@intCast(wt_monotonic_ns())) catch |err| {
            std.log.err("VSR KV tick: {s}", .{@errorName(err)});
            return error.Unsupported;
        };
        return;
    }
    if (message.source <= udp_endpoint or message.source > udp_endpoint + @as(rt.Endpoint, member_count)) {
        std.log.err("VSR invalid message source={} kind={}", .{ message.source, message.kind });
        return error.InvalidConfiguration;
    }
    const id: u8 = @intCast(message.source - udp_endpoint);
    if (id == local) return error.InvalidConfiguration;
    switch (message.kind) {
        @backingInt(ClusterKind.to_replica) => {
            const bytes = context.block(message) orelse return error.InvalidConfiguration;
            // Return the borrowed buffer before the replica sends any replies.
            try context.send(.{
                .target = message.source,
                .kind = @backingInt(ClusterKind.inbound_released),
                .block_id = message.block_id,
            });
            if (message.aux == 3) {
                cluster.receiveControl(id - 1, bytes, @intCast(wt_monotonic_ns()));
            } else if (message.aux == 2) {
                cluster.receiveApi(id - 1, bytes);
            } else {
                cluster.receive(id - 1, message.aux == 1, bytes);
            }
        },
        @backingInt(ClusterKind.outbound_released) => try peers[id - 1].application.release(id, .outbound, message.block_id),
        else => return error.InvalidConfiguration,
    }
}

pub fn init(network: *net.NetworkBus, config: *[48]u8, device: ?SectorDevice, blocks: ?storage.BlockStore, heap: ?[]u8, vcpus: u8, counter: *const fn () u64, images: []const rt.NativeImage) !void {
    cpu_count = vcpus;
    const test_management = std.mem.eql(u8, config[0..8], "MGMTEST1");
    contour_mode = !cluster.enabled and std.mem.eql(u8, config[0..8], "MEMB0001");
    http_enabled = cluster.enabled and std.mem.eql(u8, config[0..8], "NODEHTTP");
    if (cluster.enabled and cluster.pinned and http_enabled) return error.InsecureTransport;
    const standalone_wt = cluster.enabled and (std.mem.eql(u8, config[0..8], "NODE0001") or
        std.mem.eql(u8, config[0..8], "EBSNODE1"));
    const standalone = standalone_wt or http_enabled;
    gate_enabled = cluster.enabled and (standalone_wt or test_management or std.mem.eql(u8, config[0..8], "MGMT0001"));
    member_count = if (standalone) 1 else net.mesh_nodes;
    bus = network;
    local = if (standalone)
        (net.meshNode(bus.local_mac) orelse 1)
    else
        (net.meshNode(bus.local_mac) orelse return error.InvalidGuestAddress);
    if (contour_mode and local == 2) gate_enabled = true;
    if (local > member_count) return error.InvalidGuestAddress;
    if (bus.ticks_per_second == 0) return error.InvalidGuestClock;
    const key = if (gate_enabled) blk: {
        var hash: [32]u8 = undefined;
        var sha = std.crypto.hash.sha2.Sha256.init(.{});
        sha.update("detonation-gates/v1");
        sha.update(config[8..40]);
        sha.final(&hash);
        break :blk std.fmt.bytesToHex(hash, .lower);
    } else undefined;
    // The management seed survives a service restart. QUIC randomness and
    // the VSR replica nonce must still change for every boot.
    var boot_seed: [32]u8 = undefined;
    var boot_hash = std.crypto.hash.sha2.Sha256.init(.{});
    boot_hash.update("detonation-boot/v1");
    boot_hash.update(config[8..48]);
    boot_hash.final(&boot_seed);
    random = .init(boot_seed);
    @memset(config[8..40], 0);
    const epoch = std.mem.readInt(i64, config[40..48], .little);
    epoch_seconds = if (cluster.enabled) @divTrunc(epoch, std.time.ns_per_s) else epoch;
    started_ns = wt_monotonic_ns();
    arena = .init(&memory);
    const allocator = arena.allocator();
    if (cluster.enabled and gate_enabled) {
        mosaic_rpc.body = try allocator.alloc(u8, gates.max_payload);
        mosaic_rpc.output = try allocator.alloc(u8, gates.max_payload);
    }
    if (contour_mode) {
        contour_done = false;
        contour_reported = false;
        contour_rx_len = @splat(0);
        contour_gate_to_exp_len = 0;
        contour_gate_to_user_len = 0;
        if (local == 1) contour_user = contour.UserNode.init();
        if (local == 2) {
            contour_gate = try contour.GateNode.init(allocator);
            const request = @import("gate_options").certificate_request;
            if (request.len != 0) try issuance.begin(request);
        }
        if (local == 3) contour_exp = contour.ExpansionNode.init(allocator);
    }

    const certificate = if (member_count > 1 or gate_enabled) blk: {
        try credentials.load();
        const cert = credentials.entries[0].cert;
        std.crypto.hash.sha2.Sha256.hash(cert.cert_chain_der[0], &pins[0], .{});
        break :blk cert;
    } else null;
    routines[0] = .{ .endpoint = udp_endpoint, .handle = udpCompletion };

    var index: usize = 1;
    for (1..@as(usize, member_count) + 1) |id| {
        const remote: u8 = @intCast(id);
        if (remote == local) continue;
        const peer = &peers[remote - 1];
        peer.* = .{
            .id = remote,
            .protocol = .{
                .role = undefined,
                .local = quic.address.ipv4(ip(local), port),
                .remote = quic.address.ipv4(ip(remote), port),
                .udp = udp_endpoint,
                .timer = udp_endpoint,
            },
        };
        if (local < remote) {
            const client = try allocator.create(quic.Connection);
            try connect(peer, client, allocator);
            peer.protocol.role = .{ .client = client };
        } else {
            const server = try allocator.create(quic.ConnectionManager);
            var retry_key: [16]u8 = undefined;
            var reset_key: [16]u8 = undefined;
            random.fill(&retry_key);
            random.fill(&reset_key);
            server.* = .init(allocator, .{
                .cert_chain_der = certificate.?.cert_chain_der,
                .private_key_bytes = certificate.?.private_key_bytes,
                .alpn = &alpn,
            }, connection_config, retry_key, reset_key);
            server.max_connections = gates.quic_max_connections;
            peer.protocol.role = .{ .server = server };
        }
        routines[index] = .{ .endpoint = peer.endpoint(), .handle = Peer.handle, .user_data = peer };
        index += 1;
    }
    sets[0] = .{ .id = 1, .routines = routines[0..index], .autostart = true };
    if (cluster.enabled) {
        sets[1] = .{ .id = 2, .routines = &replica_routines, .autostart = true };
        sets[2] = .{ .id = ptah_endpoint, .routines = &.{.{ .endpoint = ptah_endpoint, .handle = cluster.handlePtah, .manages_sets = true }}, .autostart = true };
        sets[3] = .{ .id = mosaic_endpoint, .routines = &mosaic_routines, .autostart = true };
    }
    if (gate_enabled) {
        const server = try allocator.create(quic.ConnectionManager);
        var retry_key: [16]u8 = undefined;
        var reset_key: [16]u8 = undefined;
        random.fill(&retry_key);
        random.fill(&reset_key);
        server.* = .init(allocator, .{
            .cert_chain_der = certificate.?.cert_chain_der,
            .private_key_bytes = certificate.?.private_key_bytes,
            .alpn = if (contour_mode) &.{gates.h3_gateway.alpn_h3} else &gates.alpn,
        }, .{
            .disable_pmtud = true,
            .max_idle_timeout = gates.quic_idle_timeout_ms,
            .handshake_timeout = gates.quic_handshake_timeout_ms,
            .initial_max_data = gates.quic_connection_window,
            .initial_max_stream_data_bidi_remote = gates.quic_stream_window,
            .initial_max_streams_bidi = gates.quic_max_streams_bidi,
            .initial_max_streams_uni = 16,
        }, retry_key, reset_key);
        server.max_connections = gates.quic_max_connections;
        http_engine = .{
            .callbacks = .{
                .ingress = if (contour_mode) ingressRequest else null,
                .read_setting = h3ReadSetting,
                .mosaic = gatewayMosaic,
                .script = gatewayScripts,
                .hw = h3ReadHw,
                .node_number = h3NodeNumber,
                .fresh_nodes = h3FreshNodes,
            },
        };
        gate = .{
            .protocol = .{
                .role = .{ .server = server },
                .local = quic.address.ipv4(ip(local), gates.port),
                .remote = quic.address.ipv4(ip(management_peer), management_source_port),
                .udp = udp_endpoint,
                .timer = udp_endpoint,
            },
            .authorize = if (cluster.enabled and cluster.pinned) cluster.authorize else null,
            .submit_security = if (cluster.enabled and cluster.pinned) cluster.submitSecurity else null,
            .entropy = &random,
            .key = key,
            .snapshot = gatewaySnapshot,
            .hw = gatewayHw,
            .mosaic = gatewayMosaic,
            .configuration = gatewayConfig,
            .ptah = gatewayPtah,
            .script = gatewayScripts,
            .h3 = .{ .engine = &http_engine },
        };
        ext_local_ip = ip(local);
        http1 = .{ .engine = &http_engine };
        gate_routines[0] = .{ .endpoint = gates_endpoint, .handle = gateHandler, .user_data = &gate };
        if (cluster.enabled) sets[4] = .{ .id = gates_endpoint, .routines = &gate_routines, .autostart = true };
    }
    const count = if (cluster.enabled and !gate_enabled) sets.len - 1 else sets.len;
    const user_data: *anyopaque = if (http_enabled) &http_state else network;
    try runtime.init(sets[0..count], .trusted, user_data);
    if (cluster.enabled and gate_enabled) try runtime.install(&.{.{
        .id = cluster.script_service.vm_endpoint,
        .autostart = true,
        .routines = &.{
            .{ .endpoint = cluster.script_service.vm_endpoint, .handle = cluster.script_service.Service.run, .user_data = &cluster.script },
            .{ .endpoint = cluster.script_service.db_endpoint, .handle = cluster.script_service.Service.database, .user_data = &cluster.script },
        },
    }});
    try runtime.installImages(images);
    runtime.counter = counter;
    const udp = udpContext();
    if (gate_enabled) {
        try udp.registerBlock(gates_rx_block, &gate.rx);
        try udp.registerBlock(gates_tx_block, &gate.tx);
    }
    for (1..@as(usize, member_count) + 1) |id| {
        if (id == local) continue;
        const peer = &peers[id - 1];
        try udp.registerBlock(peer.rxBlock(), &peer.receive_buffer);
        try udp.registerBlock(peer.txBlock(), &peer.transmit_buffer);
        if (cluster.enabled) {
            const peer_context: rt.Context = .{ .runtime = &runtime, .routine = &routines[if (id < local) id else id - 1] };
            for (0..Application.shared_count) |slot| {
                try peer_context.registerBlock(Application.blockId(peer.id, .inbound, slot), &peer.application.inbound_blocks[slot].bytes);
                try replicaContext().registerBlock(Application.blockId(peer.id, .outbound, slot), &peer.application.outbound_blocks[slot].bytes);
            }
        }
    }
    if (cluster.enabled) {
        var nonce: [16]u8 = undefined;
        random.fill(&nonce);
        try cluster.init(.{
            .index = local - 1,
            .count = member_count,
            .nonce = std.mem.readInt(u128, &nonce, .little) | 1,
            .epoch = @intCast(epoch),
            .now = @intCast(wt_monotonic_ns()),
            .device = device orelse return error.MissingStorage,
            .blocks = blocks orelse return error.MissingBuddy,
            .memory = heap orelse return error.MissingClusterMemory,
            .send = sendWire,
            .api_test = test_management or std.mem.eql(u8, config[0..8], "PTAH0001"),
            .kv_test = std.mem.eql(u8, config[0..8], "QMSH0001"),
        });
        if (gate_enabled) {
            try cluster.installScripts(gateContext());
            std.log.warn("[detonation] GATES + HTTP3 READY port={d} mac={x:0>2}:{x:0>2}:{x:0>2}:{x:0>2}:{x:0>2}:{x:0>2}", .{
                gates.port,
                bus.local_mac[0], bus.local_mac[1], bus.local_mac[2],
                bus.local_mac[3], bus.local_mac[4], bus.local_mac[5],
            });
        }
        if (http_enabled) {
            http_state.bus = network;
            http_state.length = try cluster.readHw(&http_state.data);
            try runtime.start(hw_http.endpoint);
        }
    }
}

fn udpContext() rt.Context {
    return .{ .runtime = &runtime, .routine = &routines[0] };
}

pub fn tick() !bool {
    const context = udpContext();
    var rx_count: usize = 0;
    if (http_enabled) {
        ipc.dispatch(&bus.router, ipc.queue_capacity);
        if (!tcp.poll(bus)) return error.TcpInit;
        if (bus.tcp_state != 0 and !http_ready) {
            std.log.warn("HW HTTP READY port=80", .{});
            http_ready = true;
        }
    } else {
        rx_count = receiveDatagrams(context);
        if (gate_enabled) {
            ipc.dispatch(&bus.router, ipc.queue_capacity);
            _ = tcp.poll(bus);
            http1.poll(bus);
        }
    }

    var complete = true;
    const now = wt_monotonic_ns();
    const poll = now >= next_poll;
    if (poll) next_poll = now + std.time.ns_per_ms;
    const wake_tx = poll or rx_count > 0 or (cluster.enabled and gate_enabled and mosaic_rpc.id != null and mosaic_rpc.result == null);
    for (1..@as(usize, member_count) + 1) |id| {
        if (id == local) continue;
        const peer = &peers[id - 1];
        complete = complete and peer.read == payload.len;
        if (!wake_tx or peer.tx_in_use) continue;
        peer.tx_in_use = if (poll)
            try scheduleTransmit(context, peer.endpoint(), peer.txBlock())
        else
            scheduleTransmitBuffer(context, peer.endpoint(), peer.txBlock());
    }
    if (cluster.enabled and poll) {
        try scheduleTick(context, replica_endpoint);
        try scheduleTick(context, ptah_endpoint);
        if (gate_enabled and cluster.script.vm_retry != null) try scheduleTick(context, cluster.script_service.vm_endpoint);
        if (gate_enabled and (cluster.script.pending != null or cluster.script.db_retry != null)) try scheduleTick(context, cluster.script_service.db_endpoint);
    }
    if (cluster.enabled and gate_enabled and mosaic_rpc.id != null and mosaic_rpc.result == null) {
        try scheduleTick(context, replica_endpoint);
        try scheduleTick(context, mosaic_endpoint);
    }
    if (poll and http_enabled) try schedule(context, hw_http.endpoint, hw_http.tick);
    if (gate_enabled) {
        if (contour_mode and poll) {
            const previous = issuance.phase;
            issuance.tick(nowMillis()) catch |err| std.log.err("Gate certificate workflow: {s}", .{@errorName(err)});
            if (issuance.phase != previous and (issuance.phase == .issued or issuance.phase == .failed))
                std.log.warn("Gate certificate workflow {s}", .{@tagName(issuance.phase)});
        }
        if (poll) {
            const server = gate.protocol.role.server;
            for (server.entries.items) |entry| _ = server.tickEntry(entry);
            server.freeDeadEntries();
        }
        gate.pollDirect();
        var tx_burst: usize = 0;
        const tx_cap: usize = if (ext_ip[0] == 10 and ext_ip[1] == 44 and ext_ip[2] == 0 and ext_ip[3] == 254) gate.tx.len else 1200;
        while (tx_burst < 64) : (tx_burst += 1) {
            const tx = gate.transmitDirect(gate.tx[0..tx_cap]) orelse break;
            sendFramePort(management_peer, tx.port, gate.tx[0..tx.len]);
        }
    }
    // Drain a full batch of routine/IPC completions in one reactor pass.
    _ = try runtime.tickBatch(rt.Runtime.default_batch_budget);
    if (cluster.enabled) cluster.reportNode(&runtime, @intCast(now), bus.ticks_per_second, cpu_count);
    if (contour_mode) return false;
    return complete and !cluster.enabled;
}

fn receiveDatagrams(context: rt.Context) usize {
    var count: usize = 0;
    const pending: usize = (bus.rx.tail +% net.ring_capacity -% bus.rx.head) % net.ring_capacity;
    var processed: usize = 0;
    while (processed < pending) : (processed += 1) {
        const frame = bus.rx.pop() orelse break;
        const datagram = parseFrame(frame) orelse {
            // Preserve non-mesh/non-gate frames (ARP, TCP) for tcp_stack.
            if (gate_enabled) {
                var copy: [net.max_frame_size]u8 = undefined;
                const flen = @min(frame.len, copy.len);
                @memcpy(copy[0..flen], frame[0..flen]);
                _ = bus.rx.push(copy[0..flen]);
            }
            continue;
        };
        count += 1;
        if (datagram.source == management_peer) {
            ext_mac = frame[6..12].*;
            ext_ip = frame[26..30].*;
            ext_local_ip = frame[30..34].*;
            gate.receiveDirect(datagram.bytes, datagram.src_port);
            continue;
        }
        const peer = &peers[datagram.source - 1];
        var peer_guard: usize = 0;
        while (peer.rx_in_use and peer_guard < 16) : (peer_guard += 1) {
            _ = runtime.tickBatch(8) catch {};
        }
        if (peer.rx_in_use) {
            bus.dropped +%= 1;
            continue;
        }
        @memcpy(peer.receive_buffer[0..datagram.bytes.len], datagram.bytes);
        context.send(.{
            .target = peer.endpoint(),
            .kind = @backingInt(quic.Kind.receive),
            .block_id = peer.rxBlock(),
            .length = @intCast(datagram.bytes.len),
        }) catch {
            bus.dropped +%= 1;
            continue;
        };
        peer.rx_in_use = true;
        _ = runtime.tickBatch(8) catch {};
    }
    return count;
}

fn scheduleTick(context: rt.Context, endpoint: rt.Endpoint) !void {
    try schedule(context, endpoint, @backingInt(ClusterKind.tick));
}

fn schedule(context: rt.Context, endpoint: rt.Endpoint, kind: u16) !void {
    context.send(.{ .target = endpoint, .kind = kind }) catch |err| switch (err) {
        error.QueueFull => {}, // The next poll retries without advancing the service.
        else => return err,
    };
}

fn scheduleTransmitBuffer(context: rt.Context, endpoint: rt.Endpoint, block: u32) bool {
    context.send(.{
        .target = endpoint,
        .kind = @backingInt(quic.Kind.transmit_buffer),
        .block_id = block,
        .length = max_datagram,
    }) catch return false;
    return true;
}

fn scheduleTransmit(context: rt.Context, endpoint: rt.Endpoint, block: u32) !bool {
    context.send(.{ .target = endpoint, .kind = @backingInt(quic.Kind.timer) }) catch |err| switch (err) {
        error.QueueFull => return false,
        else => return err,
    };
    context.send(.{
        .target = endpoint,
        .kind = @backingInt(quic.Kind.transmit_buffer),
        .block_id = block,
        .length = max_datagram,
    }) catch |err| switch (err) {
        error.QueueFull => return false,
        else => return err,
    };
    return true;
}

pub fn report() void {
    if (http_enabled) return;
    std.log.warn("QUIC mesh {}: frames rx={} tx={} dropped={} delivered={}", .{
        local, bus.received, bus.transmitted, bus.dropped, runtime.bus.delivered,
    });
    for (1..@as(usize, member_count) + 1) |id| {
        if (id == local) continue;
        const peer = &peers[id - 1];
        const connection = switch (peer.protocol.role) {
            .client => |client| client,
            .server => |server| if (server.entries.items.len != 0) server.entries.items[0].conn else continue,
        };
        std.log.warn("QUIC mesh peer {}: {s} read={}", .{ id, @tagName(connection.state), peer.read });
    }
}

fn gatewayHw(writer: *std.Io.Writer) anyerror!void {
    if (cluster.enabled) try cluster.writeHw(writer);
}

fn gatewaySnapshot(writer: *std.Io.Writer) anyerror!void {
    if (cluster.enabled) try cluster.writeSnapshot(@intCast(wt_monotonic_ns()), writer);
}

fn udpCompletion(context: rt.Context, message: rt.Message) rt.Error!void {
    if (gate_enabled and message.source == gates_endpoint) {
        if (message.flags & rt.delivery_error != 0 or message.status != 0) return error.InvalidConfiguration;
        switch (message.kind) {
            @backingInt(quic.Kind.received) => gate.rx_busy = false,
            @backingInt(quic.Kind.transmit_ready) => {
                gate.tx_busy = false;
                const data = context.block(message) orelse return error.InvalidConfiguration;
                if (data.len != 0) {
                    sendFrame(management_peer, data);
                    gate.tx_busy = scheduleTransmitBuffer(context, gates_endpoint, gates_tx_block);
                }
            },
            else => return error.InvalidConfiguration,
        }
        return;
    }
    if (message.source <= udp_endpoint or message.source > udp_endpoint + @as(rt.Endpoint, member_count) or
        message.flags & rt.delivery_error != 0 or message.status != 0) return error.InvalidConfiguration;
    const peer = &peers[message.source - udp_endpoint - 1];
    switch (message.kind) {
        @backingInt(quic.Kind.received) => peer.rx_in_use = false,
        @backingInt(quic.Kind.transmit_ready) => {
            peer.tx_in_use = false;
            const data = context.block(message) orelse return error.InvalidConfiguration;
            if (data.len != 0) {
                sendFrame(peer.id, data);
                peer.tx_in_use = scheduleTransmitBuffer(context, peer.endpoint(), peer.txBlock());
            }
        },
        else => return error.InvalidConfiguration,
    }
}

fn ip(node: u8) [4]u8 {
    return .{ 10, 44, 0, node };
}

fn parseFrame(frame: []const u8) ?struct { source: u8, src_port: u16, bytes: []const u8 } {
    if (frame.len < header_len or frame[14] != 0x45 or frame[23] != 17 or
        std.mem.readInt(u16, frame[12..14], .big) != 0x0800 or
        std.mem.readInt(u16, frame[20..22], .big) & 0x3fff != 0 or
        !std.mem.eql(u8, frame[0..6], &bus.local_mac)) return null;
    const ip_len = std.mem.readInt(u16, frame[16..18], .big);
    const udp_len = std.mem.readInt(u16, frame[38..40], .big);
    const src_port = std.mem.readInt(u16, frame[34..36], .big);
    const dst_port = std.mem.readInt(u16, frame[36..38], .big);
    if (udp_len < 8 or udp_len > max_datagram + 8 or ip_len != udp_len + 20 or
        @as(usize, ip_len) + 14 > frame.len) return null;
    if (gate_enabled and dst_port == gates.port and src_port != 0) {
        if (contour_mode and !std.mem.eql(u8, frame[30..34], &ip(local))) return null;
        return .{ .source = management_peer, .src_port = src_port, .bytes = frame[header_len..][0 .. udp_len - 8] };
    }
    if (!std.mem.eql(u8, frame[30..34], &ip(local))) return null;
    const source = net.meshNode(frame[6..12].*) orelse return null;
    if (source > member_count or source == local or !std.mem.eql(u8, frame[26..30], &ip(source))) return null;
    if (src_port != port or dst_port != port) return null;
    return .{ .source = source, .src_port = src_port, .bytes = frame[header_len..][0 .. udp_len - 8] };
}

fn sendFrame(remote: u8, data: []const u8) void {
    sendFramePort(remote, if (remote == management_peer) management_source_port else port, data);
}

fn sendFramePort(remote: u8, dst_port: u16, data: []const u8) void {
    var frame: [header_len + max_datagram]u8 = undefined;
    @memset(frame[0..header_len], 0);
    if (remote == management_peer) {
        frame[0..6].* = ext_mac;
    } else {
        frame[0..5].* = net.mesh_mac_prefix;
        frame[5] = remote;
    }
    frame[6..12].* = bus.local_mac;
    std.mem.writeInt(u16, frame[12..14], 0x0800, .big);
    frame[14] = 0x45;
    std.mem.writeInt(u16, frame[16..18], @intCast(data.len + 28), .big);
    frame[22] = 64;
    frame[23] = 17;
    frame[26..30].* = if (remote == management_peer) ext_local_ip else ip(local);
    frame[30..34].* = if (remote == management_peer) ext_ip else ip(remote);
    var sum: u32 = 0;
    var index: usize = 14;
    while (index < 34) : (index += 2) sum += std.mem.readInt(u16, frame[index..][0..2], .big);
    while (sum >> 16 != 0) sum = (sum & 0xffff) + (sum >> 16);
    std.mem.writeInt(u16, frame[24..26], ~@as(u16, @truncate(sum)), .big);
    std.mem.writeInt(u16, frame[34..36], if (remote == management_peer) gates.port else port, .big);
    std.mem.writeInt(u16, frame[36..38], dst_port, .big);
    std.mem.writeInt(u16, frame[38..40], @intCast(data.len + 8), .big);
    @memcpy(frame[header_len..][0..data.len], data);
    _ = bus.tx.push(frame[0 .. header_len + data.len]);
}

fn nowMillis() u64 {
    return @intCast(@divTrunc(wt_monotonic_ns(), std.time.ns_per_ms));
}

fn ingressRequest(id: u64, owner: http_app.OwnerTag, request: http_app.Request) ?http_app.Result {
    if (owner == .http1) {
        if (!std.mem.eql(u8, request.method, "GET")) return .{ .status = 405 };
        const value = issuance.lookup(request.target) orelse return .{ .status = 404 };
        return .{ .status = 200, .body = value, .content_type = "text/plain" };
    }
    return external_calls.poll(id, request, wt_monotonic_ns());
}

fn gatewayPtah(id: u64, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8 {
    if (comptime !cluster.enabled) return "unavailable";
    return cluster.jobRequest(id, method, body, @intCast(wt_monotonic_ns()), writer);
}

fn gatewayConfig(id: u64, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8 {
    if (comptime !cluster.enabled) return "unavailable";
    return cluster.configRequest(id, method, body, @intCast(wt_monotonic_ns()), writer);
}

fn gatewayMosaic(id: u64, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8 {
    if (mosaic_rpc.id != id) {
        if (method.len > mosaic_rpc.method.len) return "unknown_method";
        if (body.len > mosaic_rpc.body.len) return "invalid_arguments";
        mosaic_rpc.id = id;
        mosaic_rpc.result = null;
        mosaic_rpc.method_len = method.len;
        mosaic_rpc.body_len = body.len;
        @memcpy(mosaic_rpc.method[0..method.len], method);
        @memcpy(mosaic_rpc.body[0..body.len], body);
    }
    if (mosaic_rpc.result) |code| {
        if (code.len == 0) try writer.writeAll(mosaic_rpc.output[0..mosaic_rpc.output_len]);
        return code;
    }
    return null;
}

fn mosaicHandler(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.flags & rt.delivery_error != 0) return error.InvalidConfiguration;
    if (message.source == udp_endpoint and message.kind == @backingInt(ClusterKind.tick)) {
        const id = mosaic_rpc.id orelse return;
        if (mosaic_rpc.result != null) return;
        var writer = std.Io.Writer.fixed(mosaic_rpc.output);
        mosaic_rpc.result = cluster.mosaicRequest(
            id,
            mosaic_rpc.method[0..mosaic_rpc.method_len],
            mosaic_rpc.body[0..mosaic_rpc.body_len],
            @intCast(wt_monotonic_ns()),
            &writer,
        ) catch "response_too_large";
        mosaic_rpc.output_len = writer.buffered().len;
        return;
    }
    if (message.source <= udp_endpoint or message.source > udp_endpoint + @as(rt.Endpoint, member_count) or
        message.kind != @backingInt(ClusterKind.to_replica) or message.aux != 3)
        return error.InvalidConfiguration;
    const bytes = context.block(message) orelse return error.InvalidConfiguration;
    try context.send(.{
        .target = message.source,
        .kind = @backingInt(ClusterKind.inbound_released),
        .block_id = message.block_id,
    });
    cluster.receiveMosaic(@intCast(message.source - udp_endpoint - 1), bytes);
}

fn gateContext() rt.Context {
    return .{ .runtime = &runtime, .routine = &gate_routines[0] };
}
fn gateHandler(ctx: rt.Context, m: rt.Message) rt.Error!void {
    if (cluster.enabled and m.source == cluster.script_service.vm_endpoint) return cluster.script.complete(m);
    try gates.Gateway.handle(ctx, m);
}
fn gatewayScripts(id: u64, service: []const u8, method: []const u8, body: []const u8, writer: *std.Io.Writer) anyerror!?[]const u8 {
    if (comptime !cluster.enabled) return "unavailable";
    return cluster.script.request(gateContext(), id, service, method, body, writer);
}
fn h3ReadSetting(pointer: []const u8, writer: *std.Io.Writer) anyerror!bool {
    if (comptime !cluster.enabled) return false;
    return cluster.readSetting(pointer, writer);
}
fn h3ReadHw(buf: *[storage.min_block_size]u8) anyerror!usize {
    if (comptime !cluster.enabled) return error.Unavailable;
    return cluster.readHw(buf);
}
fn h3NodeNumber() u8 {
    if (comptime !cluster.enabled) return local;
    return cluster.nodeNumber();
}
fn h3FreshNodes() u8 {
    if (comptime !cluster.enabled) return 1;
    return cluster.freshNodes(@intCast(wt_monotonic_ns()));
}
