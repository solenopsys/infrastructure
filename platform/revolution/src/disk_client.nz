//! Sector device adapter. Commands use the existing disk router and share payload blocks.
const std = @import("std");
const ipc = @import("ipc_abi");
const storage = @import("storage_abi");
const abi = @import("revolution-abi");

const client: ipc.ProgramId = 0xfffe;
const block_id: ipc.BlockId = 1;
const sector = 512;
pub const Driver = abi.rutine.LegacyEntry;

pub const Disk = struct {
    driver: Driver,
    base: u64,
    bus: storage.BuddyBlocksSystemBus = .{},
    request_id: u32 = 0,

    pub fn initialize(self: *Disk) !void {
        if (!self.poll() or !ipc.register(&self.bus.router, client) or self.bus.error_code != 0)
            return error.DiskInit;
    }

    pub fn device(self: *Disk) abi.storage.SectorDevice {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }

    fn read(context: *anyopaque, offset: u64, buffer: []u8) !void {
        const self: *Disk = @ptrCast(@alignCast(context));
        try self.sectors(ipc.Kind.disk_read, offset, buffer);
    }

    fn write(context: *anyopaque, offset: u64, buffer: []const u8) !void {
        const self: *Disk = @ptrCast(@alignCast(context));
        try self.sectors(ipc.Kind.disk_write, offset, @constCast(buffer));
    }

    fn flush(context: *anyopaque) !void {
        const self: *Disk = @ptrCast(@alignCast(context));
        try self.request(ipc.Kind.disk_flush, 0, null);
    }

    fn sectors(self: *Disk, kind: u16, offset: u64, buffer: []u8) !void {
        if (offset % sector != 0 or buffer.len % sector != 0) return error.UnalignedDiskRequest;
        var rest = buffer;
        var lba = (try std.math.add(u64, self.base, offset)) / sector;
        while (rest.len != 0) {
            const count = @min(rest.len, 1024 * 1024);
            try self.request(kind, std.math.cast(u32, lba) orelse return error.DiskRange, rest[0..count]);
            lba += count / sector;
            rest = rest[count..];
        }
    }

    fn poll(self: *Disk) bool {
        return self.driver(@ptrCast(&self.bus), @sizeOf(storage.BuddyBlocksSystemBus)) != 0;
    }

    fn request(self: *Disk, kind: u16, lba: u32, buffer: ?[]u8) !void {
        const router = &self.bus.router;
        if (buffer) |bytes| {
            if (!ipc.registerBlock(router, block_id, client, bytes.ptr, @intCast(bytes.len))) return error.DiskBuffer;
        }
        self.request_id +%= 1;
        if (!ipc.send(router, .{
            .source = client,
            .target = ipc.Program.disk,
            .kind = kind,
            .request_id = self.request_id,
            .block_id = if (buffer == null) 0 else block_id,
            .length = if (buffer) |bytes| @intCast(bytes.len) else 0,
            .aux = lba,
        })) return error.DiskQueue;

        for (0..4_000_000) |_| {
            ipc.dispatch(router, ipc.queue_capacity);
            if (!self.poll()) return error.DiskDriver;
            ipc.dispatch(router, ipc.queue_capacity);
            const result = ipc.receive(router, client) orelse continue;
            if (buffer != null and !ipc.unregisterBlock(router, block_id, client)) return error.DiskBuffer;
            if (result.source != ipc.Program.disk or result.kind != ipc.Kind.disk_complete or
                result.request_id != self.request_id or result.status != 0) return error.DiskOperation;
            return;
        }
        // The caller must stop the node: a timed-out DMA may still own the buffer.
        @panic("disk request timed out");
    }
};
