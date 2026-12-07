const ipc = @import("ipc_abi");

const dispatch_budget: usize = 16;

/// Router service block: deliver queued message descriptors to the mailbox
/// selected by `target`. Payload bytes stay in the referenced memory block.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(ipc.RouterBus)) return 0;
    const bus: *ipc.RouterBus = @ptrCast(@alignCast(memory));
    ipc.dispatch(bus, dispatch_budget);
    return 1;
}
