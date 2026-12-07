// Small-response benchmark fixture. Production TCP and HTTP programs run unchanged.
const net = @import("net_abi");
const ipc = @import("ipc_abi");

const body_base: ipc.BlockId = 0x3000;
var bodies: [net.max_connections][3]u8 = @splat(.{ 'O', 'K', '\n' });
var body_busy: [net.max_connections]bool = @splat(false);
var deferred: [net.max_connections]?ipc.Message = @splat(null);
var pending: ipc.MessageRing = .{};
var initialized = false;

fn pendingSpace() usize {
    const used = if (pending.tail >= pending.head)
        pending.tail - pending.head
    else
        ipc.queue_capacity - pending.head + pending.tail;
    return ipc.queue_capacity - 1 - used;
}

fn queueResponse(message: ipc.Message, index: usize) bool {
    if (pendingSpace() < 2) return false;
    _ = pending.push(.{ .source = ipc.Program.zrun, .target = ipc.Program.tcp, .kind = ipc.Kind.tcp_recycle, .connection_id = message.connection_id, .block_id = message.block_id });
    _ = pending.push(.{ .source = ipc.Program.zrun, .target = message.source, .kind = ipc.Kind.zrun_complete, .connection_id = message.connection_id, .request_id = message.request_id, .block_id = body_base + @as(u32, @intCast(index)), .length = bodies[index].len });
    body_busy[index] = true;
    return true;
}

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
        for (&bodies, 0..) |*body, index| {
            if (!ipc.registerBlock(&bus.router, body_base + @as(u32, @intCast(index)), ipc.Program.zrun, body, body.len)) return 0;
        }
        initialized = true;
    }
    flush(bus);
    for (0..ipc.queue_capacity) |_| {
        if ((pending.tail + 1) % ipc.queue_capacity == pending.head) break;
        const message = ipc.receive(&bus.router, ipc.Program.zrun) orelse break;
        if (message.kind == ipc.Kind.tcp_send_complete and message.block_id >= body_base and message.block_id < body_base + net.max_connections) {
            body_busy[message.block_id - body_base] = false;
        } else if (message.kind == ipc.Kind.zrun_execute and message.block_id >= 1 and message.block_id <= net.max_connections) {
            const index: usize = message.block_id - 1;
            if (!queueResponse(message, index)) deferred[index] = message;
        }
    }
    for (&deferred, 0..) |*slot, index| {
        if (body_busy[index]) continue;
        if (slot.*) |message| {
            if (queueResponse(message, index)) slot.* = null;
        }
    }
    flush(bus);
    return 0;
}
