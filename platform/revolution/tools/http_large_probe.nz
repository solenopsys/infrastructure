// QEMU fixture: return a pre-existing 1 MiB block with a nonzero offset.
// The production HTTP and TCP images run unchanged.
const std = @import("std");
const net = @import("net_abi");
const ipc = @import("ipc_abi");
const body_base: ipc.BlockId = 0x3000;
const body_offset = 17;
var bodies: [net.max_connections][net.max_send_size + 32]u8 align(4096) = undefined;
const Job = struct { message: ipc.Message, seed: u8 };
var jobs: [net.max_connections]?Job = @splat(null);
var held: [net.max_connections]bool = @splat(false);
var pending: ipc.MessageRing = .{};
var initialized = false;

fn flush(bus: *net.NetworkBus) void {
    for (0..ipc.queue_capacity) |_| {
        if (pending.head == pending.tail) return;
        if (!ipc.send(&bus.router, pending.messages[pending.head])) return;
        _ = pending.pop();
    }
}
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(net.NetworkBus)) return 0;
    const bus: *net.NetworkBus = @ptrCast(@alignCast(memory));
    if (!initialized) {
        if (!ipc.register(&bus.router, ipc.Program.zrun)) return 0;
        for (&bodies, 0..) |*body, index| if (!ipc.registerBlock(&bus.router, body_base + @as(u32, @intCast(index)), ipc.Program.zrun, body, body.len)) return 0;
        initialized = true;
    }
    flush(bus);
    for (0..ipc.queue_capacity) |_| {
        if ((pending.tail + 1) % ipc.queue_capacity == pending.head) break;
        const message = ipc.receive(&bus.router, ipc.Program.zrun) orelse break;
        if (message.kind == ipc.Kind.tcp_send_complete and message.block_id >= body_base and message.block_id < body_base + net.max_connections) {
            held[message.block_id - body_base] = false;
        } else if (message.kind == ipc.Kind.zrun_execute and message.block_id >= 1 and message.block_id <= net.max_connections) {
            const bytes = ipc.getBlock(&bus.router, message.block_id, ipc.Program.zrun, 0, net.tcp_message_data_size) orelse continue;
            var seed: u8 = 0;
            if (std.mem.indexOf(u8, bytes, "X-Probe-Seed: ")) |start| {
                const value = bytes[start + "X-Probe-Seed: ".len ..];
                const end = std.mem.indexOf(u8, value, "\r\n") orelse 0;
                seed = std.fmt.parseInt(u8, value[0..end], 10) catch 0;
            }
            jobs[message.block_id - 1] = .{ .message = message, .seed = seed };
            _ = pending.push(.{ .source = ipc.Program.zrun, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_recycle, .connection_id = message.connection_id, .block_id = message.block_id });
        }
    }
    for (&jobs, 0..) |*slot, index| {
        if (held[index] or (pending.tail + 1) % ipc.queue_capacity == pending.head) continue;
        const job = slot.* orelse continue;
        for (bodies[index][body_offset..][0..net.max_send_size], 0..) |*byte, offset| byte.* = @as(u8, @intCast(offset % 251)) ^ job.seed;
        _ = pending.push(.{ .source = ipc.Program.zrun, .target = job.message.source, .kind = ipc.Kind.zrun_complete, .connection_id = job.message.connection_id, .request_id = job.message.request_id, .block_id = body_base + @as(u32, @intCast(index)), .offset = body_offset, .length = net.max_send_size });
        held[index] = true;
        slot.* = null;
    }
    flush(bus);
    return 0;
}
