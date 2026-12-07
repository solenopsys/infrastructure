const storage = @import("storage_abi");

const expected = "MICROCORE DISK BLOCK ZERO\n";

/// Request block zero once, then validate the payload returned by virtio-blk.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(storage.StorageBus)) return 0;
    const bus: *storage.StorageBus = @ptrCast(@alignCast(memory));
    if (bus.magic != storage.storage_magic) return 0;

    if (bus.request_id == 0 and bus.completed_id == 0) {
        bus.block_index = 0;
        bus.status = 0xff;
        bus.bytes_read = 0;
        bus.request_id = 1;
        bus.request_ready = true;
        return 0;
    }
    if (bus.completed_id != 1) return 0;
    if (bus.status != 0 or bus.bytes_read != storage.block_size) return 2;
    for (expected, 0..) |byte, index| {
        if (bus.data[index] != byte) return 3;
    }
    for (bus.data[expected.len..]) |byte| {
        if (byte != 0xa5) return 4;
    }
    return 1;
}
