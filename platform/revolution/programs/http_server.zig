const net = @import("net_abi");
const service = @import("http-service");

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(net.NetworkBus)) return 0;
    const bus: *net.NetworkBus = @ptrCast(@alignCast(memory));
    _ = service.poll(bus, .{});
    return 0;
}
