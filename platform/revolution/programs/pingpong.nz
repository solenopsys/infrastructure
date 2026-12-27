const std = @import("std");
const net = @import("net_abi");

pub const listen_port: u16 = 19007;
const guest_ipv4 = [_]u8{ 10, 0, 2, 15 };

fn read16(bytes: []const u8, index: usize) u16 {
    return (@as(u16, bytes[index]) << 8) | bytes[index + 1];
}

fn write16(bytes: []u8, index: usize, value: u16) void {
    bytes[index] = @truncate(value >> 8);
    bytes[index + 1] = @truncate(value);
}

fn swapBytes(bytes: []u8, a: usize, b: usize, length: usize) void {
    for (0..length) |index| {
        const temporary = bytes[a + index];
        bytes[a + index] = bytes[b + index];
        bytes[b + index] = temporary;
    }
}

fn addWords(sum_start: u32, bytes: []const u8) u32 {
    var sum = sum_start;
    var index: usize = 0;
    while (index + 1 < bytes.len) : (index += 2) {
        sum += (@as(u32, bytes[index]) << 8) | bytes[index + 1];
    }
    if (index < bytes.len) sum += @as(u32, bytes[index]) << 8;
    return sum;
}

fn finishChecksum(sum_start: u32) u16 {
    var sum = sum_start;
    while (sum >> 16 != 0) sum = (sum & 0xffff) + (sum >> 16);
    return @truncate(~sum);
}

fn checksum(bytes: []const u8) u16 {
    return finishChecksum(addWords(0, bytes));
}

fn arpReply(input: []const u8, local_mac: [6]u8, output: []u8) ?usize {
    if (input.len < 42 or read16(input, 12) != 0x0806) return null;
    if (read16(input, 14) != 1 or read16(input, 16) != 0x0800 or input[18] != 6 or input[19] != 4 or read16(input, 20) != 1) return null;
    if (!std.mem.eql(u8, input[38..42], &guest_ipv4)) return null;

    @memcpy(output[0..42], input[0..42]);
    @memcpy(output[0..6], input[22..28]);
    @memcpy(output[6..12], &local_mac);
    write16(output, 20, 2);
    @memcpy(output[22..28], &local_mac);
    @memcpy(output[28..32], &guest_ipv4);
    @memcpy(output[32..38], input[22..28]);
    @memcpy(output[38..42], input[28..32]);
    return 42;
}

fn ipv4UdpEcho(input: []const u8, output: []u8) ?usize {
    const ethernet_size = 14;
    if (input.len < ethernet_size + 20 or read16(input, 12) != 0x0800) return null;

    const version_ihl = input[ethernet_size];
    const ip_header_size: usize = @as(usize, version_ihl & 0x0f) * 4;
    if (version_ihl >> 4 != 4 or ip_header_size < 20 or input.len < ethernet_size + ip_header_size) return null;

    const ip_total_size: usize = read16(input, ethernet_size + 2);
    if (ip_total_size < ip_header_size + 8 or ip_total_size > input.len - ethernet_size) return null;
    if (input[ethernet_size + 9] != 17) return null;
    const fragments = read16(input, ethernet_size + 6);
    if (fragments & 0x3fff != 0) return null; // no fragmentation in the MVP

    const udp = ethernet_size + ip_header_size;
    const udp_size: usize = read16(input, udp + 4);
    if (udp_size < 8 or udp_size > ip_total_size - ip_header_size or read16(input, udp + 2) != listen_port) return null;

    const frame_size = ethernet_size + ip_total_size;
    @memcpy(output[0..frame_size], input[0..frame_size]);
    swapBytes(output, 0, 6, 6);
    swapBytes(output, ethernet_size + 12, ethernet_size + 16, 4);
    const source_port = read16(output, udp);
    const destination_port = read16(output, udp + 2);
    write16(output, udp, destination_port);
    write16(output, udp + 2, source_port);

    write16(output, ethernet_size + 10, 0);
    write16(output, ethernet_size + 10, checksum(output[ethernet_size .. ethernet_size + ip_header_size]));

    write16(output, udp + 6, 0);
    var udp_sum = addWords(0, output[ethernet_size + 12 .. ethernet_size + 20]);
    udp_sum += 17 + @as(u32, @intCast(udp_size));
    udp_sum = addWords(udp_sum, output[udp .. udp + udp_size]);
    var udp_checksum = finishChecksum(udp_sum);
    if (udp_checksum == 0) udp_checksum = 0xffff;
    write16(output, udp + 6, udp_checksum);
    return frame_size;
}

const mesh_source_port = listen_port + 1;
const mesh_magic = "DNET";
var next_probe_at: u64 = 0;

fn probeFrame(source: u8, destination: u8) [60]u8 {
    var frame: [60]u8 = @splat(0);
    @memcpy(frame[0..5], &net.mesh_mac_prefix);
    frame[5] = destination;
    @memcpy(frame[6..11], &net.mesh_mac_prefix);
    frame[11] = source;
    write16(&frame, 12, 0x0800);
    frame[14] = 0x45;
    write16(&frame, 16, frame.len - 14);
    frame[22] = 64;
    frame[23] = 17;
    frame[26..30].* = .{ 10, 44, 0, source };
    frame[30..34].* = .{ 10, 44, 0, destination };
    write16(&frame, 24, checksum(frame[14..34]));
    write16(&frame, 34, mesh_source_port);
    write16(&frame, 36, listen_port);
    write16(&frame, 38, frame.len - 34);
    @memcpy(frame[42..46], mesh_magic);
    frame[46] = source;
    frame[47] = destination;
    return frame;
}

fn meshStep(bus: *net.NetworkBus, local: u8) usize {
    var handled: usize = 0;
    while (bus.rx.pop()) |frame| {
        if (frame.len != 60 or read16(frame, 12) != 0x0800 or
            frame[14] != 0x45 or frame[23] != 17 or
            !std.mem.eql(u8, frame[30..34], &.{ 10, 44, 0, local }) or
            !std.mem.eql(u8, frame[0..6], &bus.local_mac) or
            !std.mem.eql(u8, frame[42..46], mesh_magic)) continue;
        const peer = net.meshNode(frame[6..12].*) orelse continue;
        if (peer == local or !std.mem.eql(u8, frame[26..30], &.{ 10, 44, 0, peer })) continue;

        if (read16(frame, 34) == listen_port and read16(frame, 36) == mesh_source_port) {
            if (frame[46] != local or frame[47] != peer) continue;
            bus.mesh_replies |= @as(u8, 1) << @intCast(peer - 1);
        } else {
            if (read16(frame, 34) != mesh_source_port or frame[46] != peer or frame[47] != local) continue;
            var reply: [net.max_frame_size]u8 = undefined;
            const length = ipv4UdpEcho(frame, &reply) orelse continue;
            if (bus.tx.push(reply[0..length])) handled += 1;
        }
    }

    if (bus.clock_ticks >= next_probe_at) {
        next_probe_at = bus.clock_ticks + @max(bus.ticks_per_second / 10, 1);
        for (1..net.mesh_nodes + 1) |id| {
            if (id == local or bus.mesh_replies & (@as(u8, 1) << @intCast(id - 1)) != 0) continue;
            const frame = probeFrame(local, @intCast(id));
            _ = bus.tx.push(&frame);
        }
    }
    return handled;
}

/// One cooperative echo-server step over the driver's shared RX/TX rings.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(net.NetworkBus)) return 0;
    const bus: *net.NetworkBus = @ptrCast(@alignCast(memory));
    if (net.meshNode(bus.local_mac)) |local| return meshStep(bus, local);
    var handled: usize = 0;
    while (bus.rx.pop()) |frame| {
        var response: [net.max_frame_size]u8 = undefined;
        const length = arpReply(frame, bus.local_mac, &response) orelse ipv4UdpEcho(frame, &response) orelse continue;
        if (bus.tx.push(response[0..length])) {
            if (read16(frame, 12) == 0x0806) {
                bus.arp_replies +%= 1;
            } else {
                bus.echoed +%= 1;
            }
            handled += 1;
        } else bus.dropped +%= 1;
    }
    return handled;
}
