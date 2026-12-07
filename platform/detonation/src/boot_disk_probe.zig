const std = @import("std");
const boot = @import("disk_boot_abi");
const ipc = @import("ipc_abi");
const storage = @import("storage_abi");

const client: ipc.ProgramId = 0xfffe;
const block_id: ipc.BlockId = 1;
const marker = "DETONATION-DISK-RESTART-1";

pub fn check(driver: boot.ProgramEntry, lba: u32) ![]const u8 {
    var bus: storage.BuddyBlocksSystemBus = .{};
    var bytes: [storage.block_size]u8 align(64) = @splat(0);
    if (driver(@ptrCast(&bus), @sizeOf(storage.BuddyBlocksSystemBus)) == 0 or
        !ipc.register(&bus.router, client) or
        !ipc.registerBlock(&bus.router, block_id, client, &bytes, bytes.len))
        return error.DiskInit;
    try request(driver, &bus, ipc.Kind.disk_read, 1, lba);
    if (std.mem.eql(u8, bytes[0..marker.len], marker))
        return "[detonation] BOOT DISK RESTART PASS\r\n";
    for (bytes) |byte| if (byte != 0) return error.UnexpectedDiskData;

    @memcpy(bytes[0..marker.len], marker);
    try request(driver, &bus, ipc.Kind.disk_write, 2, lba);
    try request(driver, &bus, ipc.Kind.disk_flush, 3, 0);
    return "[detonation] BOOT DISK WRITE+FLUSH PASS\r\n";
}

fn request(driver: boot.ProgramEntry, bus: *storage.BuddyBlocksSystemBus, kind: u16, id: u32, lba: u32) !void {
    const flush = kind == ipc.Kind.disk_flush;
    if (!ipc.send(&bus.router, .{
        .source = client,
        .target = ipc.Program.disk,
        .kind = kind,
        .request_id = id,
        .block_id = if (flush) 0 else block_id,
        .length = if (flush) 0 else storage.block_size,
        .aux = lba,
    })) return error.DiskQueue;

    for (0..1_000_000) |_| {
        ipc.dispatch(&bus.router, ipc.queue_capacity);
        if (driver(@ptrCast(bus), @sizeOf(storage.BuddyBlocksSystemBus)) == 0) return error.DiskDriver;
        ipc.dispatch(&bus.router, ipc.queue_capacity);
        const completion = ipc.receive(&bus.router, client) orelse continue;
        if (completion.source != ipc.Program.disk or completion.kind != ipc.Kind.disk_complete or
            completion.request_id != id or completion.status != 0)
            return error.DiskOperation;
        return;
    }
    return error.DiskTimeout;
}
