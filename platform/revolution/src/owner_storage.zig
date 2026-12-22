//! One Owner runs the physical disk and Buddy endpoints for a boot disk.
const std = @import("std");
const abi = @import("revolution-abi");
const ipc = @import("ipc_abi");
const rt = @import("rutineset");
const Buddy = @import("buddy_service.zig").Service;
const Legacy = @import("block-store").Store;

const client: ipc.ProgramId = 0xfffe;
const client_block: ipc.BlockId = 1;
const sector_size = 512;

pub const Storage = struct {
    owner: rt.Runtime = .{},
    buddy: Buddy,
    base_lba: u32,
    request_id: u32 = 0,
    diagnostic_reads: u8 = 0,
    legacy: Legacy = undefined,
    allocator: std.heap.FixedBufferAllocator = undefined,

    pub fn init(self: *Storage, driver: rt.NativeImage, base_lba: u32, layout: abi.storage.BlockLayout, memory: []u8) !void {
        if (layout.buddy_offset % sector_size != 0) return error.UnalignedBuddyExtent;
        const buddy_lba = std.math.cast(u32, @as(u64, base_lba) + layout.buddy_offset / sector_size) orelse return error.DiskRange;
        self.* = .{
            .buddy = .{ .allocator = undefined, .base_lba = buddy_lba, .page_client = client },
            .base_lba = base_lba,
        };
        self.allocator = .init(memory);
        self.buddy.allocator = self.allocator.allocator();
        try self.owner.init(&.{.{
            .id = ipc.Program.buddy,
            .autostart = true,
            .routines = &.{self.buddy.routine()},
        }}, .trusted, self);
        try self.owner.installImages(&.{driver});
        if (!ipc.register(&self.owner.bus, client)) return error.DiskRegistration;
        const capacity = try self.request(ipc.Program.disk, ipc.Kind.disk_capacity, ipc.Kind.disk_complete, 0, null);
        if (capacity.status != 0) {
            std.log.err("disk capacity failed status={d}", .{capacity.status});
            return error.DiskOperation;
        }
        std.log.warn("disk capacity sectors={d}", .{capacity.aux});
        const sector_count = (@as(u64, capacity.connection_id) << 32) | capacity.aux;
        if (sector_count < @as(u64, buddy_lba) + abi.storage.max_block_size / sector_size) return error.BuddyExtentTooSmall;
        self.legacy = .{ .device = self.device(), .base = layout.legacy_base, .size = layout.legacy_size };
    }

    pub fn device(self: *Storage) abi.storage.SectorDevice {
        return .{ .context = self, .read = read, .write = write, .flush = flush, .write_batch = writeBatch };
    }

    pub fn blocks(self: *Storage) abi.storage.BlockStore {
        return .{ .context = self, .get = get, .put = put, .get_var = getVar, .put_var = putVar, .put_verified = putVerified };
    }

    fn putVerified(context: *anyopaque, group: *const abi.storage.VerifiedGroup, bytes: []const u8) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        if (self.buddy.verified != null or bytes.len > abi.storage.group_limit * abi.storage.max_block_size) return error.InvalidBlockSize;
        self.buddy.verified = group;
        defer self.buddy.verified = null;
        const reply = try self.request(ipc.Program.buddy, ipc.Kind.buddy_verified_group, ipc.Kind.buddy_complete, 0, @constCast(bytes));
        if (reply.status != 0) return error.BuddyWrite;
    }

    fn get(context: *anyopaque, hash: [32]u8, bytes: *[4096]u8) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        self.buddy.page_hash = hash;
        const reply = try self.request(ipc.Program.buddy, ipc.Kind.buddy_page_get, ipc.Kind.buddy_complete, 0, bytes);
        if (reply.status == ipc.Kind.buddy_not_found) {
            if (self.legacy.size == 0) return error.NotFound;
            try self.legacy.get(hash, bytes);
            return;
        }
        if (reply.status != 0) return error.BuddyRead;
    }

    fn put(context: *anyopaque, hash: [32]u8, bytes: *const [4096]u8) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        if (!LegacyFormat.valid(hash, bytes)) return error.InvalidHash;
        // The synchronous write path only reads the registered page.
        const reply = try self.request(ipc.Program.buddy, ipc.Kind.buddy_page_put, ipc.Kind.buddy_complete, 0, @constCast(bytes));
        if (reply.status != 0) {
            std.log.err("Buddy page put failed status={d}", .{reply.status});
            return error.BuddyWrite;
        }
        if (!std.mem.eql(u8, &self.buddy.page_hash, &hash)) {
            std.log.err("Buddy page put hash mismatch", .{});
            return error.BuddyWrite;
        }
    }

    fn getVar(context: *anyopaque, hash: [32]u8, bytes: []u8) !void {
        if (bytes.len < abi.storage.min_block_size or bytes.len > abi.storage.max_block_size or !std.math.isPowerOfTwo(bytes.len))
            return error.InvalidBlockSize;
        if (bytes.len == 4096) return get(context, hash, bytes[0..4096]);
        const self: *Storage = @ptrCast(@alignCast(context));
        self.buddy.page_hash = hash;
        const reply = try self.request(ipc.Program.buddy, ipc.Kind.buddy_page_get, ipc.Kind.buddy_complete, 0, bytes);
        if (reply.status == ipc.Kind.buddy_not_found) return error.NotFound;
        if (reply.status != 0) return error.BuddyRead;
    }

    fn putVar(context: *anyopaque, hash: [32]u8, bytes: []const u8) !void {
        if (bytes.len < abi.storage.min_block_size or bytes.len > abi.storage.max_block_size or !std.math.isPowerOfTwo(bytes.len))
            return error.InvalidBlockSize;
        const self: *Storage = @ptrCast(@alignCast(context));
        const reply = try self.request(ipc.Program.buddy, ipc.Kind.buddy_page_put, ipc.Kind.buddy_complete, 0, @constCast(bytes));
        if (reply.status != 0) {
            std.log.err("Buddy variable page put failed status={d}", .{reply.status});
            return error.BuddyWrite;
        }
        if (!std.mem.eql(u8, &self.buddy.page_hash, &hash)) {
            std.log.err("Buddy variable page put hash mismatch", .{});
            return error.BuddyWrite;
        }
    }

    const LegacyFormat = @import("block-store");

    fn read(context: *anyopaque, offset: u64, bytes: []u8) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        try self.sectors(ipc.Kind.disk_read, offset, bytes);
    }

    fn write(context: *anyopaque, offset: u64, bytes: []const u8) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        try self.sectors(ipc.Kind.disk_write, offset, @constCast(bytes));
    }

    fn writeBatch(context: *anyopaque, ops: []const abi.storage.WriteOp) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        if (ops.len == 0) return;
        const max_batch: usize = 8;
        var pos: usize = 0;
        while (pos < ops.len) {
            const end = @min(pos + max_batch, ops.len);
            const slice = ops[pos..end];
            var registered: usize = 0;
            var sent: usize = 0;
            defer {
                for (0..registered) |i| {
                    if (!ipc.unregisterBlock(&self.owner.bus, client_block + @as(ipc.BlockId, @intCast(i)), client)) {
                        @panic("storage routine did not return batched shared block");
                    }
                }
            }
            for (slice, 0..) |op, i| {
                if (op.offset % sector_size != 0 or op.bytes.len == 0 or
                    op.bytes.len > abi.storage.max_block_size or op.bytes.len % sector_size != 0)
                {
                    return error.UnalignedDiskRequest;
                }
                const lba = std.math.cast(u32, @as(u64, self.base_lba) + op.offset / sector_size) orelse return error.DiskRange;
                const bid = client_block + @as(ipc.BlockId, @intCast(i));
                if (!ipc.registerBlock(&self.owner.bus, bid, client, @constCast(op.bytes.ptr), @intCast(op.bytes.len))) {
                    return error.DiskBuffer;
                }
                registered += 1;
                self.request_id +%= 1;
                if (!ipc.send(&self.owner.bus, .{
                    .source = client,
                    .target = ipc.Program.disk,
                    .kind = ipc.Kind.disk_write,
                    .request_id = self.request_id,
                    .block_id = bid,
                    .length = @intCast(op.bytes.len),
                    .aux = lba,
                })) return error.DiskQueueFull;
                sent += 1;
            }
            var completed: usize = 0;
            var failed = false;
            for (0..4_000_000) |_| {
                self.owner.tick() catch return error.StorageRuntime;
                while (ipc.receive(&self.owner.bus, client)) |reply| {
                    if (reply.kind == ipc.Kind.disk_complete) {
                        if (reply.status != 0 or reply.flags & ipc.delivery_error != 0) failed = true;
                        completed += 1;
                    }
                }
                if (completed >= sent) break;
            }
            if (completed < sent or failed) return error.DiskOperation;
            pos = end;
        }
    }

    fn flush(context: *anyopaque) !void {
        const self: *Storage = @ptrCast(@alignCast(context));
        const reply = try self.request(ipc.Program.disk, ipc.Kind.disk_flush, ipc.Kind.disk_complete, 0, null);
        if (reply.status != 0) return error.DiskOperation;
    }

    fn sectors(self: *Storage, kind: u16, offset: u64, bytes: []u8) !void {
        if (offset % sector_size != 0 or bytes.len % sector_size != 0) return error.UnalignedDiskRequest;
        var remaining = bytes;
        var lba = @as(u64, self.base_lba) + offset / sector_size;
        while (remaining.len != 0) {
            const count = @min(remaining.len, abi.storage.max_block_size);
            const reply = try self.request(ipc.Program.disk, kind, ipc.Kind.disk_complete, std.math.cast(u32, lba) orelse return error.DiskRange, remaining[0..count]);
            if (reply.status != 0) return error.DiskOperation;
            if (kind == ipc.Kind.disk_read and self.diagnostic_reads < 4 and count >= 8) {
                self.diagnostic_reads += 1;
                const driver_word = (@as(u64, reply.connection_id) << 32) | reply.aux;
                std.log.warn("storage read lba={d} bytes={d} driver=0x{x} owner=0x{x}", .{
                    lba,
                    count,
                    driver_word,
                    std.mem.readInt(u64, remaining[0..8], .little),
                });
            }
            lba += count / sector_size;
            remaining = remaining[count..];
        }
    }

    fn request(self: *Storage, target: ipc.ProgramId, kind: u16, completion: u16, aux: u32, bytes: ?[]u8) !ipc.Message {
        if (bytes) |buffer| {
            if (!ipc.registerBlock(&self.owner.bus, client_block, client, buffer.ptr, @intCast(buffer.len))) return error.DiskBuffer;
        }
        defer if (bytes != null) {
            if (!ipc.unregisterBlock(&self.owner.bus, client_block, client)) @panic("storage routine did not return shared block");
        };
        self.request_id +%= 1;
        if (!ipc.send(&self.owner.bus, .{
            .source = client,
            .target = target,
            .kind = kind,
            .request_id = self.request_id,
            .block_id = if (bytes != null) client_block else 0,
            .length = if (bytes) |buffer| @intCast(buffer.len) else 0,
            .aux = aux,
        })) return error.DiskQueue;
        for (0..4_000_000) |_| {
            self.owner.tick() catch @panic("storage Owner failed with a command in flight");
            if (ipc.receiveReply(&self.owner.bus, client, target, self.request_id, completion)) |reply| return reply;
        }
        @panic("storage Owner timed out with a command in flight");
    }
};
