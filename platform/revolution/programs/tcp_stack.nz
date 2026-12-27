const std = @import("std");
const net = @import("net_abi");
const ipc = @import("ipc_abi");

const guest_ip = [_]u8{ 10, 0, 2, 15 };
const ethernet_len: usize = 14;
const ip_len: usize = 20;
const tcp_len: usize = 20;
const mss: usize = net.tcp_message_data_size;
const tcp_flags_ack: u8 = 0x10;
const tcp_flags_psh: u8 = 0x08;
const tcp_flags_rst: u8 = 0x04;
const tcp_flags_syn: u8 = 0x02;
const tcp_flags_fin: u8 = 0x01;
const retransmit_half_seconds: u64 = 2;
const max_in_flight_segments: u32 = 128;
const tcp_syn_options = [_]u8{ 2, 4, @truncate(mss >> 8), @truncate(mss), 3, 3, 0, 1 };
const State = enum { free, syn_received, established, closing, draining };

const Connection = struct {
    id: u32 = 0,
    state: State = .free,
    remote_mac: [6]u8 = @splat(0),
    local_ip: [4]u8 = guest_ip,
    remote_ip: [4]u8 = @splat(0),
    remote_port: u16 = 0,
    local_port: u16 = 0,
    send_next: u32 = 0,
    receive_next: u32 = 0,
    remote_window: u32 = 0,
    remote_window_scale: u8 = 0,
    window_scaling: bool = false,
    remote_mss: u16 = mss,
    ip_id: u16 = 1,
    retry_at: u64 = 0,
    idle_at: u64 = 0,
    retries: u8 = 0,
    outstanding: bool = false,
    outstanding_fin: bool = false,
    remote_fin_received: bool = false,
    last_frame: [net.max_frame_size]u8 = @splat(0),
    last_length: usize = 0,
    operation: ?ipc.Message = null,
    sent: u32 = 0,
    acknowledged: u32 = 0,
    operation_sequence: u32 = 0,
    completion_pending: bool = false,
    completion_status: net.TcpStatus = .ok,
    pending_close: bool = false,
    connected_pending: bool = false,
    peer_closed_pending: bool = false,
    closed_sent: bool = false,
    rx_loaned: bool = false,
};
var connections: [net.max_connections]Connection = @splat(.{});
var tcp_data: [net.max_connections][mss]u8 align(16) = @splat(@splat(0));
var tcp_registered = false;
var listen_port: u16 = 0;
var listener: ipc.ProgramId = ipc.Program.http;
var next_connection_id: u32 = 1;
var next_initial_sequence: u32 = 0x1020_3040;
var transmit_cursor: usize = 0;
var rejected_reply: ?ipc.Message = null;

fn rxBlock(index: usize) ipc.BlockId {
    return @intCast(index + 1);
}
fn findConnection(id: u32) ?*Connection {
    for (&connections) |*connection| if (connection.state != .free and connection.id == id) return connection;
    return null;
}
fn deadline(bus: *const net.NetworkBus) u64 {
    return bus.clock_ticks +% @max(bus.ticks_per_second, 1) * 30;
}
fn event(bus: *net.NetworkBus, connection: *const Connection, kind: u16) bool {
    return ipc.send(&bus.router, .{ .source = ipc.Program.tcp, .target = listener, .kind = kind, .connection_id = connection.id });
}
fn terminate(bus: *net.NetworkBus, connection: *Connection, status: net.TcpStatus) void {
    if (status == .timeout) _ = sendTcp(bus, connection, tcp_flags_rst | tcp_flags_ack, &.{}, false);
    connection.state = .draining;
    connection.outstanding = false;
    connection.outstanding_fin = false;
    connection.pending_close = false;
    if (connection.operation != null) {
        connection.completion_pending = true;
        connection.completion_status = status;
    }
}
fn read16(bytes: []const u8, offset: usize) u16 {
    return (@as(u16, bytes[offset]) << 8) | bytes[offset + 1];
}
fn read32(bytes: []const u8, offset: usize) u32 {
    return (@as(u32, bytes[offset]) << 24) | (@as(u32, bytes[offset + 1]) << 16) | (@as(u32, bytes[offset + 2]) << 8) | bytes[offset + 3];
}
fn write16(bytes: []u8, offset: usize, value: u16) void {
    bytes[offset] = @truncate(value >> 8);
    bytes[offset + 1] = @truncate(value);
}
fn write32(bytes: []u8, offset: usize, value: u32) void {
    bytes[offset] = @truncate(value >> 24);
    bytes[offset + 1] = @truncate(value >> 16);
    bytes[offset + 2] = @truncate(value >> 8);
    bytes[offset + 3] = @truncate(value);
}
fn addWords(start: u32, bytes: []const u8) u32 {
    var sum = start;
    var i: usize = 0;
    while (i + 1 < bytes.len) : (i += 2) sum += (@as(u32, bytes[i]) << 8) | bytes[i + 1];
    if (i < bytes.len) sum += @as(u32, bytes[i]) << 8;
    return sum;
}
fn finishChecksum(start: u32) u16 {
    var sum = start;
    while (sum >> 16 != 0) sum = (sum & 0xffff) + (sum >> 16);
    return @truncate(~sum);
}
fn checksum(bytes: []const u8) u16 {
    return finishChecksum(addWords(0, bytes));
}
fn tcpChecksum(ip: []const u8, segment: []const u8) u16 {
    var sum = addWords(0, ip[12..20]);
    sum += 6 + @as(u32, @intCast(segment.len));
    sum = addWords(sum, segment);
    return finishChecksum(sum);
}
fn pushFrame(bus: *net.NetworkBus, frame: []const u8) bool {
    return bus.tx.push(frame);
}
fn timeoutTicks(bus: *const net.NetworkBus) u64 {
    return @max(bus.ticks_per_second / retransmit_half_seconds, 1);
}
fn sendTcp(bus: *net.NetworkBus, connection: *Connection, flags: u8, payload: []const u8, remember: bool) bool {
    return sendTcpSequence(bus, connection, flags, payload, remember, connection.send_next);
}
fn sendTcpSequence(bus: *net.NetworkBus, connection: *Connection, flags: u8, payload: []const u8, remember: bool, sequence: u32) bool {
    const tcp_header_len = tcp_len + if (flags & tcp_flags_syn != 0) tcp_syn_options.len else 0;
    const segment_len = tcp_header_len + payload.len;
    const frame_len = ethernet_len + ip_len + segment_len;
    if (frame_len > net.max_frame_size) return false;
    var frame: [net.max_frame_size]u8 = @splat(0);
    const ip = frame[ethernet_len .. ethernet_len + ip_len];
    const tcp = frame[ethernet_len + ip_len .. frame_len];
    @memcpy(frame[0..6], &connection.remote_mac);
    @memcpy(frame[6..12], &bus.local_mac);
    write16(frame[12..], 0, 0x0800);
    ip[0] = 0x45;
    write16(ip, 2, @intCast(ip_len + segment_len));
    write16(ip, 4, connection.ip_id);
    connection.ip_id +%= 1;
    write16(ip, 6, 0x4000);
    ip[8] = 64;
    ip[9] = 6;
    @memcpy(ip[12..16], &connection.local_ip);
    @memcpy(ip[16..20], &connection.remote_ip);
    write16(ip, 10, checksum(ip));
    write16(tcp, 0, connection.local_port);
    write16(tcp, 2, connection.remote_port);
    write32(tcp, 4, sequence);
    write32(tcp, 8, connection.receive_next);
    tcp[12] = @as(u8, @intCast(tcp_header_len / 4)) << 4;
    tcp[13] = flags;
    write16(tcp, 14, if (connection.rx_loaned) 0 else @intCast(net.tcp_message_data_size));
    if (flags & tcp_flags_syn != 0) @memcpy(tcp[tcp_len..][0..tcp_syn_options.len], &tcp_syn_options);
    if (payload.len > 0) @memcpy(tcp[tcp_header_len..][0..payload.len], payload);
    write16(tcp, 16, tcpChecksum(ip, tcp));
    if (!pushFrame(bus, frame[0..frame_len])) return false;
    if (remember) {
        @memcpy(connection.last_frame[0..frame_len], frame[0..frame_len]);
        connection.last_length = frame_len;
        connection.retry_at = bus.clock_ticks +% timeoutTicks(bus);
        connection.retries = 0;
        connection.outstanding = true;
        connection.outstanding_fin = flags & tcp_flags_fin != 0;
    }
    return true;
}
fn sendArpReply(bus: *net.NetworkBus, input: []const u8) bool {
    if (input.len < 42 or read16(input, 12) != 0x0806 or read16(input, 20) != 1) return false;
    if (read16(input, 14) != 1 or read16(input, 16) != 0x0800 or input[18] != 6 or input[19] != 4) return false;
    if (!std.mem.eql(u8, input[38..42], &guest_ip)) return false;
    var reply: [42]u8 = undefined;
    @memcpy(reply[0..42], input[0..42]);
    @memcpy(reply[0..6], input[22..28]);
    @memcpy(reply[6..12], &bus.local_mac);
    write16(&reply, 20, 2);
    @memcpy(reply[22..28], &bus.local_mac);
    @memcpy(reply[28..32], &guest_ip);
    @memcpy(reply[32..38], input[22..28]);
    @memcpy(reply[38..42], input[28..32]);
    return pushFrame(bus, &reply);
}

fn processSegment(bus: *net.NetworkBus, frame: []const u8) void {
    if (frame.len < ethernet_len + ip_len + tcp_len or read16(frame, 12) != 0x0800) return;
    const ip = frame[ethernet_len..];
    if (ip[0] >> 4 != 4 or ip[9] != 6) return;
    // An ENI receives traffic for its assigned private address after VPC NAT.
    if (bus.eni) {
        if (!std.mem.eql(u8, frame[0..6], &bus.local_mac) or ip[16] == 0 or ip[16] >= 224) return;
    } else if (!std.mem.eql(u8, ip[16..20], &guest_ip)) return;
    const ihl: usize = @as(usize, ip[0] & 0x0f) * 4;
    if (ihl < ip_len or ip.len < ihl or checksum(ip[0..ihl]) != 0) return;
    const total: usize = read16(ip, 2);
    if (total < ihl + tcp_len or total > ip.len or read16(ip, 6) & 0x3fff != 0) return;
    const tcp = ip[ihl..total];
    const header_len: usize = @as(usize, tcp[12] >> 4) * 4;
    if (header_len < tcp_len or header_len > tcp.len or tcpChecksum(ip, tcp) != 0) return;
    const source_port = read16(tcp, 0);
    const destination_port = read16(tcp, 2);
    const sequence = read32(tcp, 4);
    const acknowledgement = read32(tcp, 8);
    const flags = tcp[13];
    const payload = tcp[header_len..];
    var index: ?usize = null;
    for (&connections, 0..) |*candidate, i| {
        if (candidate.state != .free and candidate.local_port == destination_port and candidate.remote_port == source_port and
            std.mem.eql(u8, &candidate.remote_ip, ip[12..16]) and std.mem.eql(u8, &candidate.local_ip, ip[16..20]))
        {
            index = i;
            break;
        }
    }
    if (index == null) {
        if (listen_port == 0 or destination_port != listen_port or flags & tcp_flags_syn == 0 or flags & (tcp_flags_ack | tcp_flags_rst) != 0) return;
        for (&connections, 0..) |*candidate, i| if (candidate.state == .free) {
            index = i;
            break;
        };
        const slot = index orelse return;
        const connection = &connections[slot];
        connection.* = .{ .id = next_connection_id, .state = .syn_received, .local_port = listen_port, .remote_port = source_port, .send_next = next_initial_sequence, .receive_next = sequence +% 1, .remote_window = read16(tcp, 14), .idle_at = deadline(bus) };
        next_connection_id +%= 1;
        if (next_connection_id == 0) next_connection_id = 1;
        next_initial_sequence +%= 0x1_0001;
        @memcpy(&connection.remote_mac, frame[6..12]);
        @memcpy(&connection.local_ip, ip[16..20]);
        @memcpy(&connection.remote_ip, ip[12..16]);
        // Parse the peer's MSS and receive-window scale from SYN options.
        var option: usize = tcp_len;
        while (option < header_len) {
            const kind = tcp[option];
            if (kind == 0) break;
            if (kind == 1) {
                option += 1;
                continue;
            }
            if (option + 2 > header_len) break;
            const length: usize = tcp[option + 1];
            if (length < 2 or option + length > header_len) break;
            if (kind == 2 and length == 4) connection.remote_mss = @min(@as(u16, mss), @max(read16(tcp, option + 2), 1));
            if (kind == 3 and length == 3) {
                connection.remote_window_scale = @min(tcp[option + 2], 14);
                connection.window_scaling = true;
            }
            option += length;
        }
        if (sendTcp(bus, connection, tcp_flags_syn | tcp_flags_ack, &.{}, true)) connection.send_next +%= 1;
        return;
    }
    const slot = index.?;
    const connection = &connections[slot];
    if (connection.state == .draining) return;
    if (flags & tcp_flags_rst != 0) {
        if (sequence == connection.receive_next) terminate(bus, connection, .reset);
        return;
    }
    if (connection.state == .syn_received) {
        if (flags & tcp_flags_ack == 0 or acknowledgement != connection.send_next or sequence != connection.receive_next) return;
        connection.outstanding = false;
        connection.state = .established;
        connection.connected_pending = true;
    }
    if (connection.state != .established and connection.state != .closing) return;
    if (flags & tcp_flags_ack != 0) {
        const ack_offset = acknowledgement -% connection.operation_sequence;
        const valid_data_ack = if (connection.operation != null) ack_offset >= connection.acknowledged and ack_offset <= connection.sent else false;
        if (acknowledgement == connection.send_next or valid_data_ack) {
            const advertised_window: u32 = read16(tcp, 14);
            connection.remote_window = if (connection.window_scaling and flags & tcp_flags_syn == 0)
                advertised_window << @intCast(connection.remote_window_scale)
            else
                advertised_window;
        }
        if (valid_data_ack and ack_offset > connection.acknowledged) {
            connection.acknowledged = ack_offset;
            connection.outstanding = connection.acknowledged < connection.sent;
            connection.retries = 0;
            connection.retry_at = bus.clock_ticks +% timeoutTicks(bus);
            connection.idle_at = deadline(bus);
            if (ack_offset == connection.operation.?.length) connection.completion_pending = true;
        } else if (acknowledgement == connection.send_next and connection.outstanding and connection.operation == null) {
            connection.outstanding = false;
            connection.outstanding_fin = false;
            connection.idle_at = deadline(bus);
        }
    }
    if (payload.len > 0) {
        if (connection.remote_fin_received or sequence != connection.receive_next or payload.len > mss or connection.rx_loaned or
            ipc.getBlock(&bus.router, rxBlock(slot), ipc.Program.tcp, 0, @intCast(payload.len)) == null)
        {
            _ = sendTcp(bus, connection, tcp_flags_ack, &.{}, false);
            return;
        }
        // Publish connection identity before its first receive event.
        if (connection.connected_pending) {
            if (!event(bus, connection, ipc.Kind.tcp_connected)) return;
            connection.connected_pending = false;
        }
        @memcpy(tcp_data[slot][0..payload.len], payload);
        if (!ipc.send(&bus.router, .{ .source = ipc.Program.tcp, .target = listener, .kind = ipc.Kind.tcp_data, .connection_id = connection.id, .block_id = rxBlock(slot), .length = @intCast(payload.len) })) return;
        connection.rx_loaned = true;
        connection.receive_next +%= @intCast(payload.len);
        connection.idle_at = deadline(bus);
        bus.tcp_bytes_received +%= @intCast(payload.len);
        _ = sendTcp(bus, connection, tcp_flags_ack, &.{}, false);
    }
    if (flags & tcp_flags_fin != 0 and !connection.remote_fin_received and sequence +% @as(u32, @intCast(payload.len)) == connection.receive_next) {
        connection.receive_next +%= 1;
        connection.remote_fin_received = true;
        connection.peer_closed_pending = true;
        _ = sendTcp(bus, connection, tcp_flags_ack, &.{}, false);
    } else if (flags & tcp_flags_fin != 0) _ = sendTcp(bus, connection, tcp_flags_ack, &.{}, false);
    if (connection.state == .closing and connection.remote_fin_received and !connection.outstanding_fin) terminate(bus, connection, .ok);
}

fn reject(message: ipc.Message, status: net.TcpStatus) void {
    rejected_reply = .{ .source = ipc.Program.tcp, .target = message.source, .kind = if (message.kind == ipc.Kind.tcp_send) ipc.Kind.tcp_send_complete else ipc.Kind.tcp_failure, .request_id = message.request_id, .connection_id = message.connection_id, .block_id = message.block_id, .offset = message.offset, .length = message.length, .status = @backingInt(status) };
}
fn acceptAppMessages(bus: *net.NetworkBus) void {
    if (rejected_reply) |reply| {
        if (!ipc.send(&bus.router, reply)) return;
        rejected_reply = null;
    }
    while (ipc.receive(&bus.router, ipc.Program.tcp)) |message| {
        if (message.flags & ipc.delivery_error != 0) continue;
        if (message.kind == ipc.Kind.tcp_listen) {
            if (message.aux == 0 or message.aux > 65535 or (listen_port != 0 and listen_port != message.aux)) {
                reject(message, .invalid_request);
            } else {
                listen_port = @intCast(message.aux);
                listener = message.source;
            }
        } else if (message.kind == ipc.Kind.tcp_recycle) {
            for (&connections, 0..) |*connection, i| if (message.block_id == rxBlock(i) and
                ipc.getBlock(&bus.router, message.block_id, ipc.Program.tcp, 0, mss) != null)
            {
                connection.rx_loaned = false;
                if (connection.state == .established) _ = sendTcp(bus, connection, tcp_flags_ack, &.{}, false);
                break;
            };
        } else if (findConnection(message.connection_id)) |connection| {
            switch (message.kind) {
                ipc.Kind.tcp_send => {
                    if (connection.state != .established) reject(message, .invalid_connection) else if (connection.operation != null) reject(message, .busy) else if (message.length == 0 or message.length > net.max_send_size or
                        ipc.getBlock(&bus.router, message.block_id, ipc.Program.tcp, message.offset, message.length) == null) reject(message, .invalid_request) else {
                        connection.operation = message;
                        connection.operation_sequence = connection.send_next;
                        connection.sent = 0;
                        connection.acknowledged = 0;
                        connection.completion_status = .ok;
                    }
                },
                ipc.Kind.tcp_close => connection.pending_close = true,
                else => reject(message, .invalid_request),
            }
        } else reject(message, .invalid_connection);
        if (rejected_reply != null) break;
    }
}

fn pumpConnection(bus: *net.NetworkBus, connection: *Connection, index: usize) void {
    if (connection.state == .free) return;
    if (connection.connected_pending and event(bus, connection, ipc.Kind.tcp_connected)) connection.connected_pending = false;
    if (connection.peer_closed_pending and event(bus, connection, ipc.Kind.tcp_peer_closed)) connection.peer_closed_pending = false;
    if (connection.completion_pending) {
        const operation = connection.operation.?;
        if (ipc.send(&bus.router, .{ .source = ipc.Program.tcp, .target = operation.source, .kind = ipc.Kind.tcp_send_complete, .request_id = operation.request_id, .connection_id = connection.id, .block_id = operation.block_id, .offset = operation.offset, .length = operation.length, .status = @backingInt(connection.completion_status) })) {
            connection.operation = null;
            connection.completion_pending = false;
        }
        return;
    }
    if (connection.state == .draining) {
        if (!connection.closed_sent) connection.closed_sent = event(bus, connection, ipc.Kind.tcp_closed);
        if (connection.closed_sent and !connection.rx_loaned and ipc.getBlock(&bus.router, rxBlock(index), ipc.Program.tcp, 0, mss) != null) connection.* = .{};
        return;
    }
    if (bus.clock_ticks >= connection.idle_at) {
        terminate(bus, connection, .timeout);
        return;
    }
    if (connection.outstanding) {
        if (bus.clock_ticks >= connection.retry_at) {
            if (connection.retries >= 5) {
                terminate(bus, connection, .timeout);
                return;
            }
            var retransmitted = false;
            if (connection.operation) |operation| {
                const length: u32 = @min(connection.sent - connection.acknowledged, connection.remote_mss);
                const bytes = ipc.getBlock(&bus.router, operation.block_id, ipc.Program.tcp, operation.offset + connection.acknowledged, length) orelse {
                    terminate(bus, connection, .invalid_request);
                    return;
                };
                const retries = connection.retries;
                retransmitted = sendTcpSequence(bus, connection, tcp_flags_ack | tcp_flags_psh, bytes, true, connection.operation_sequence +% connection.acknowledged);
                connection.retries = retries;
            } else retransmitted = pushFrame(bus, connection.last_frame[0..connection.last_length]);
            if (retransmitted) {
                connection.retries += 1;
                connection.retry_at = bus.clock_ticks +% timeoutTicks(bus);
            }
            return;
        }
        if (connection.operation == null) return;
    }
    if (connection.state == .syn_received) {
        if (sendTcp(bus, connection, tcp_flags_syn | tcp_flags_ack, &.{}, true)) connection.send_next +%= 1;
        return;
    }
    if (connection.operation) |operation| {
        // Honor negotiated TCP window scaling and keep enough data in flight
        // to use high-latency links. Cap bursts to 128 MSS per connection.
        const window: u32 = @min(connection.remote_window, max_in_flight_segments * @as(u32, connection.remote_mss));
        for (0..max_in_flight_segments) |_| {
            const in_flight = connection.sent - connection.acknowledged;
            if (window == 0 and in_flight == 0 and bus.clock_ticks >= connection.retry_at) {
                _ = sendTcpSequence(bus, connection, tcp_flags_ack, &.{0}, false, connection.send_next -% 1);
                connection.retry_at = bus.clock_ticks +% timeoutTicks(bus);
            }
            if (in_flight >= window) break;
            const length: u32 = @min(operation.length - connection.sent, @min(connection.remote_mss, window - in_flight));
            if (length == 0) break;
            const bytes = ipc.getBlock(&bus.router, operation.block_id, ipc.Program.tcp, operation.offset + connection.sent, length) orelse {
                terminate(bus, connection, .invalid_request);
                return;
            };
            if (!sendTcp(bus, connection, tcp_flags_ack | tcp_flags_psh, bytes, true)) break;
            connection.send_next +%= length;
            connection.sent += length;
            bus.tcp_bytes_sent +%= length;
        }
        return;
    }
    if (connection.pending_close and connection.state == .established) {
        if (sendTcp(bus, connection, tcp_flags_ack | tcp_flags_fin, &.{}, true)) {
            connection.send_next +%= 1;
            connection.pending_close = false;
            connection.state = .closing;
        }
    }
}

/// One SEND descriptor owns the entire block until ACK completion or failure.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(net.NetworkBus)) return 0;
    const bus: *net.NetworkBus = @ptrCast(@alignCast(memory));
    return @intFromBool(poll(bus));
}

pub fn poll(bus: *net.NetworkBus) bool {
    if (!tcp_registered) {
        if (!ipc.register(&bus.router, ipc.Program.tcp)) return false;
        for (&tcp_data, 0..) |*data, i| if (!ipc.registerBlock(&bus.router, rxBlock(i), ipc.Program.tcp, data, data.len)) return false;
        tcp_registered = true;
    }
    acceptAppMessages(bus);
    for (0..net.ring_capacity) |_| {
        const frame = bus.rx.pop() orelse break;
        if (!sendArpReply(bus, frame)) processSegment(bus, frame);
    }
    for (0..net.max_connections) |step| {
        const index = (transmit_cursor + step) % net.max_connections;
        pumpConnection(bus, &connections[index], index);
    }
    transmit_cursor = (transmit_cursor + 1) % net.max_connections;
    bus.tcp_state = if (listen_port != 0) 1 else 0;
    return true;
}

fn testPacket(bus: *net.NetworkBus, flags: u8, sequence: u32, acknowledgement: u32, window: u16) !void {
    try testPacketWithWindowScale(bus, flags, sequence, acknowledgement, window, null);
}

fn testPacketWithWindowScale(bus: *net.NetworkBus, flags: u8, sequence: u32, acknowledgement: u32, window: u16, scale: ?u8) !void {
    const option_len: usize = if (scale != null) 8 else 0;
    const tcp_header_len = tcp_len + option_len;
    const frame_len = ethernet_len + ip_len + tcp_header_len;
    var frame: [ethernet_len + ip_len + tcp_len + 8]u8 = @splat(0);
    write16(&frame, 12, 0x0800);
    const ip = frame[14..34];
    ip[0] = 0x45;
    write16(ip, 2, @intCast(ip_len + tcp_header_len));
    ip[8] = 64;
    ip[9] = 6;
    @memcpy(ip[12..16], &[_]u8{ 10, 0, 2, 2 });
    @memcpy(ip[16..20], &guest_ip);
    write16(ip, 10, checksum(ip));
    const tcp = frame[ethernet_len + ip_len .. frame_len];
    write16(tcp, 0, 12345);
    write16(tcp, 2, 80);
    write32(tcp, 4, sequence);
    write32(tcp, 8, acknowledgement);
    tcp[12] = @as(u8, @intCast(tcp_header_len / 4)) << 4;
    tcp[13] = flags;
    write16(tcp, 14, window);
    if (scale) |shift| {
        const options = [_]u8{ 2, 4, 0x05, 0xb4, 3, 3, shift, 1 };
        @memcpy(tcp[tcp_len..][0..options.len], &options);
    }
    write16(tcp, 16, tcpChecksum(ip, tcp));
    try std.testing.expect(bus.rx.push(frame[0..frame_len]));
    _ = microcore_entry(@ptrCast(bus), @sizeOf(net.NetworkBus));
}

test "one 1 MiB SEND retains the original block through retransmission and final ACK" {
    connections = @splat(.{});
    tcp_registered = false;
    listen_port = 0;
    rejected_reply = null;
    next_connection_id = 1;
    var bus: net.NetworkBus = .{ .clock_ticks = 1, .ticks_per_second = 1000 };
    try std.testing.expect(ipc.register(&bus.router, ipc.Program.http));
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    try std.testing.expect(ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_listen, .aux = 80 }));
    ipc.dispatch(&bus.router, 16);
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    try testPacketWithWindowScale(&bus, tcp_flags_syn, 100, 0, 65535, 7);
    const syn_ack = bus.tx.pop().?;
    try std.testing.expectEqual(@as(u8, 7 << 4), syn_ack[46]);
    try std.testing.expectEqualSlices(u8, &tcp_syn_options, syn_ack[54..62]);
    const initial = read32(syn_ack, 38) +% 1;
    try testPacket(&bus, tcp_flags_ack, 101, initial, 65535);
    try std.testing.expect(connections[0].window_scaling);
    try std.testing.expectEqual(@as(u32, 65535) << 7, connections[0].remote_window);
    ipc.dispatch(&bus.router, 16);
    const connected = ipc.receive(&bus.router, ipc.Program.http).?;
    try std.testing.expectEqual(ipc.Kind.tcp_connected, connected.kind);
    const allocation = try std.testing.allocator.alloc(u8, net.max_send_size + 17);
    defer std.testing.allocator.free(allocation);
    const body = allocation[17..];
    for (body, 0..) |*byte, index| byte.* = @truncate(index);
    try std.testing.expect(ipc.registerBlock(&bus.router, 99, ipc.Program.http, allocation.ptr, @intCast(allocation.len)));
    try std.testing.expect(ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_send, .connection_id = connected.connection_id, .request_id = 777, .block_id = 99, .offset = 17, .length = net.max_send_size }));
    ipc.dispatch(&bus.router, 16);
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    // Drop the first segment and retain the second out of order. The initial
    // flight should fill the bounded TCP window, and retransmission must restart
    // at the oldest unacknowledged byte rather than the last segment sent.
    _ = bus.tx.pop().?;
    const second_frame = bus.tx.pop().?;
    var second_payload: [mss]u8 = undefined;
    @memcpy(&second_payload, second_frame[54..]);
    var queued_offset: u32 = 2 * @as(u32, mss);
    var queued_segments: u32 = 0;
    while (bus.tx.pop()) |frame| {
        try std.testing.expectEqual(queued_offset, read32(frame, 38) -% initial);
        queued_offset += @intCast(frame.len - 54);
        queued_segments += 1;
    }
    try std.testing.expectEqual(max_in_flight_segments - 2, queued_segments);
    try std.testing.expectEqual(max_in_flight_segments * @as(u32, mss), queued_offset);
    bus.clock_ticks += 501;
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    const retransmission = bus.tx.pop().?;
    try std.testing.expectEqual(initial, read32(retransmission, 38));
    try std.testing.expectEqualSlices(u8, body[0..mss], retransmission[54..]);
    // A cumulative partial ACK permits further sends without returning ownership.
    try testPacket(&bus, tcp_flags_ack, 101, initial +% @as(u32, mss), 65535);
    try std.testing.expect(ipc.getBlock(&bus.router, 99, ipc.Program.tcp, 17, net.max_send_size) != null);
    try std.testing.expect(ipc.receive(&bus.router, ipc.Program.http) == null);
    try std.testing.expectEqualSlices(u8, body[mss..][0..mss], &second_payload);
    try testPacket(&bus, tcp_flags_ack, 101, initial +% max_in_flight_segments * @as(u32, mss), 65535);
    var received: u32 = max_in_flight_segments * @as(u32, mss);
    for (0..3000) |_| {
        while (bus.tx.pop()) |frame| {
            const offset = read32(frame, 38) -% initial;
            const data = frame[54..];
            // The retained second segment now completes the receive prefix.
            if (offset == received) {
                try std.testing.expectEqualSlices(u8, body[offset..][0..data.len], data);
                received += @intCast(data.len);
            }
        }
        try testPacket(&bus, tcp_flags_ack, 101, initial +% received, 65535);
        ipc.dispatch(&bus.router, 16);
        if (ipc.receive(&bus.router, ipc.Program.http)) |completion| {
            try std.testing.expectEqual(ipc.Kind.tcp_send_complete, completion.kind);
            try std.testing.expectEqual(@as(u32, 777), completion.request_id);
            try std.testing.expectEqual(connected.connection_id, completion.connection_id);
            try std.testing.expectEqual(@as(u32, 99), completion.block_id);
            try std.testing.expectEqual(@as(u32, 0), completion.status);
            try std.testing.expectEqual(@as(u32, net.max_send_size), received);
            const returned = ipc.getBlock(&bus.router, 99, ipc.Program.http, 17, net.max_send_size).?;
            try std.testing.expectEqual(@intFromPtr(body.ptr), @intFromPtr(returned.ptr));
            return;
        }
        bus.clock_ticks += 10;
    }
    return error.MissingCompletion;
}

test "zero window pauses a SEND and reset returns its block" {
    connections = @splat(.{});
    tcp_registered = false;
    listen_port = 0;
    rejected_reply = null;
    var bus: net.NetworkBus = .{ .clock_ticks = 1, .ticks_per_second = 1000 };
    try std.testing.expect(ipc.register(&bus.router, ipc.Program.http));
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    try std.testing.expect(ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_listen, .aux = 80 }));
    ipc.dispatch(&bus.router, 16);
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    try testPacket(&bus, tcp_flags_syn, 100, 0, 0);
    const initial = read32(bus.tx.pop().?, 38) +% 1;
    try testPacket(&bus, tcp_flags_ack, 101, initial, 0);
    ipc.dispatch(&bus.router, 16);
    const id = ipc.receive(&bus.router, ipc.Program.http).?.connection_id;
    var body: [4096]u8 = @splat(42);
    try std.testing.expect(ipc.registerBlock(&bus.router, 99, ipc.Program.http, &body, body.len));
    try std.testing.expect(ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_send, .connection_id = id, .request_id = 777, .block_id = 99, .length = body.len }));
    ipc.dispatch(&bus.router, 16);
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    bus.clock_ticks += 501;
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    const probe = bus.tx.pop().?;
    try std.testing.expectEqual(initial -% 1, read32(probe, 38));
    try std.testing.expectEqual(@as(u32, 0), connections[0].sent);
    try testPacket(&bus, tcp_flags_ack, 101, initial, 512);
    try std.testing.expectEqual(@as(usize, 512), bus.tx.pop().?.len - 54);
    try std.testing.expectEqual(@as(u32, 512), connections[0].sent);
    try testPacket(&bus, tcp_flags_rst, 101, 0, 0);
    ipc.dispatch(&bus.router, 16);
    const completion = ipc.receive(&bus.router, ipc.Program.http).?;
    try std.testing.expectEqual(ipc.Kind.tcp_send_complete, completion.kind);
    try std.testing.expectEqual(@backingInt(net.TcpStatus.reset), completion.status);
    try std.testing.expectEqual(@as(u32, 777), completion.request_id);
    try std.testing.expect(ipc.getBlock(&bus.router, 99, ipc.Program.http, 0, body.len) != null);
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    ipc.dispatch(&bus.router, 16);
    _ = ipc.receive(&bus.router, ipc.Program.http).?; // CLOSED
    try std.testing.expect(ipc.send(&bus.router, .{ .source = ipc.Program.http, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_send, .connection_id = id, .block_id = 99, .length = body.len }));
    ipc.dispatch(&bus.router, 16);
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    _ = microcore_entry(@ptrCast(&bus), @sizeOf(net.NetworkBus));
    ipc.dispatch(&bus.router, 16);
    try std.testing.expectEqual(@backingInt(net.TcpStatus.invalid_connection), ipc.receive(&bus.router, ipc.Program.http).?.status);
    try std.testing.expect(ipc.getBlock(&bus.router, 99, ipc.Program.http, 0, body.len) != null);
}
