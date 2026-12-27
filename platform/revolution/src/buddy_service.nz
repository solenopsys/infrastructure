//! Buddy's Owner endpoint and its sector-command backend.
const std = @import("std");
const abi = @import("revolution-abi");
const ipc = @import("ipc_abi");
const rt = @import("rutineset");
const buddy = @import("buddy-store");

pub const Service = struct {
    allocator: std.mem.Allocator,
    base_lba: u32,
    store: ?buddy.Store = null,
    context: rt.Context = undefined,
    request_id: u32 = 0,
    // One private storage client, one outstanding request. The digest stays
    // separate so a page can remain aligned and need no prefix or bounce buffer.
    verified: ?*const abi.storage.VerifiedGroup = null,
    page_client: ipc.ProgramId = 0,
    page_hash: [32]u8 = undefined,

    pub fn routine(self: *Service) rt.Routine {
        return .{ .endpoint = ipc.Program.buddy, .handle = handle, .user_data = self };
    }

    pub fn deinit(self: *Service) void {
        if (self.store) |*store| store.deinit();
        self.store = null;
    }

    fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
        const self = context.data(Service);
        self.context = context;
        const status: u32 = if (self.process(message)) |_| 0 else |err| switch (err) {
            error.NotFound => ipc.Kind.buddy_not_found,
            error.InvalidBlockSize, error.InvalidOutputLength => @backingInt(abi.Status.invalid_configuration),
            else => @backingInt(abi.Status.unsupported),
        };
        try context.send(.{
            .target = message.source,
            .kind = ipc.Kind.buddy_complete,
            .request_id = message.request_id,
            .block_id = message.block_id,
            .offset = message.offset,
            .length = message.length,
            .status = status,
        });
    }

    fn process(self: *Service, message: rt.Message) !void {
        const direct = switch (message.kind) {
            ipc.Kind.buddy_page_get, ipc.Kind.buddy_page_put, ipc.Kind.buddy_verified_group => true,
            ipc.Kind.buddy_get, ipc.Kind.buddy_put => false,
            else => return error.Unsupported,
        };
        if (direct and (self.page_client == 0 or message.source != self.page_client)) return error.Unsupported;
        const bytes = self.context.block(message) orelse return error.InvalidBlockSize;
        const prefix: usize = if (direct) 0 else 32;
        if (message.kind == ipc.Kind.buddy_verified_group) {
            if (self.verified == null) return error.Unsupported;
        } else if (bytes.len < prefix + 4096 or bytes.len > prefix + 1024 * 1024 or
            !std.math.isPowerOfTwo(bytes.len - prefix)) return error.InvalidBlockSize;
        if (self.store == null) {
            const capacity = try self.command(ipc.Kind.disk_capacity, 0, null);
            const sectors = (@as(u64, capacity.connection_id) << 32) | capacity.aux;
            if (sectors <= self.base_lba) return error.DiskRange;
            const size = try std.math.mul(u64, sectors - self.base_lba, 512);
            self.store = try buddy.Store.openDevice(self.allocator, .{
                .context = self,
                .read = read,
                .write = write,
                .flush = flush,
                .write_batch = writeBatch,
            }, size);
        }
        const store = &self.store.?;
        if (message.kind == ipc.Kind.buddy_verified_group) {
            const group = self.verified orelse return error.Unsupported;
            if (group.count == 0 or group.count > abi.storage.group_limit) return error.InvalidBlockSize;
            var payloads: [abi.storage.group_limit][]const u8 = undefined;
            var rest: []const u8 = bytes;
            for (group.classes[0..group.count], 0..) |class, i| {
                if (class > abi.storage.max_size_class) return error.InvalidBlockSize;
                const size = abi.storage.min_block_size << @intCast(class);
                if (rest.len < size) return error.InvalidBlockSize;
                payloads[i] = rest[0..size];
                rest = rest[size..];
            }
            if (rest.len != 0) return error.InvalidBlockSize;
            return store.putVerifiedGroup(payloads[0..group.count], group.hashes[0..group.count]);
        }
        const digest = if (direct) &self.page_hash else bytes[0..32];
        const payload = bytes[prefix..];
        switch (message.kind) {
            ipc.Kind.buddy_put, ipc.Kind.buddy_page_put => {
                const hash = try store.put(payload);
                digest.* = hash;
            },
            ipc.Kind.buddy_get, ipc.Kind.buddy_page_get => {
                if (!try store.getInto(digest.*, payload)) return error.NotFound;
            },
            else => return error.Unsupported,
        }
    }

    fn read(context: *anyopaque, offset: u64, bytes: []u8) !void {
        const self: *Service = @ptrCast(@alignCast(context));
        _ = try self.command(ipc.Kind.disk_read, offset, bytes);
    }

    fn write(context: *anyopaque, offset: u64, bytes: []const u8) !void {
        const self: *Service = @ptrCast(@alignCast(context));
        _ = try self.command(ipc.Kind.disk_write, offset, @constCast(bytes));
    }

    fn writeBatch(context: *anyopaque, ops: []const buddy.WriteOp) !void {
        const self: *Service = @ptrCast(@alignCast(context));
        if (ops.len == 0) return;
        const shared_id_base: ipc.BlockId = 0xffff_ffd0;
        const max_batch: usize = 8;
        var pos: usize = 0;
        while (pos < ops.len) {
            const end = @min(pos + max_batch, ops.len);
            const slice = ops[pos..end];
            var registered: usize = 0;
            var sent: usize = 0;
            defer {
                for (0..registered) |i| {
                    self.context.unregisterBlock(shared_id_base + @as(ipc.BlockId, @intCast(i))) catch
                        @panic("Buddy batched disk command did not return the shared block");
                }
            }
            var reqs: [max_batch]rt.Message = undefined;
            for (slice, 0..) |op, i| {
                const length = std.math.cast(u32, op.bytes.len) orelse return error.InvalidBlockSize;
                if (op.offset % 512 != 0 or length == 0 or length % 512 != 0) return error.UnalignedDiskRequest;
                const lba = std.math.cast(u32, @as(u64, self.base_lba) + op.offset / 512) orelse return error.DiskRange;
                const bid = shared_id_base + @as(ipc.BlockId, @intCast(i));
                try self.context.registerBlock(bid, @constCast(op.bytes));
                registered += 1;
                self.request_id +%= 1;
                reqs[i] = .{
                    .target = ipc.Program.disk,
                    .kind = ipc.Kind.disk_write,
                    .block_id = bid,
                    .length = length,
                    .aux = lba,
                    .request_id = self.request_id,
                };
                sent += 1;
            }
            const ok = try self.context.exchangeBatch(ipc.Program.disk, reqs[0..sent], ipc.Kind.disk_complete, 4_000_000);
            if (!ok) return error.DiskOperation;
            pos = end;
        }
    }

    fn flush(context: *anyopaque) !void {
        const self: *Service = @ptrCast(@alignCast(context));
        _ = try self.command(ipc.Kind.disk_flush, 0, null);
    }

    fn command(self: *Service, kind: u16, offset: u64, buffer: ?[]u8) !rt.Message {
        const shared_id = 0xffff_fffd;
        const length = if (buffer) |bytes| std.math.cast(u32, bytes.len) orelse return error.InvalidBlockSize else 0;
        if (offset % 512 != 0 or length % 512 != 0) return error.UnalignedDiskRequest;
        const lba = if (buffer != null)
            std.math.cast(u32, @as(u64, self.base_lba) + offset / 512) orelse return error.DiskRange
        else
            0;
        if (buffer) |bytes| try self.context.registerBlock(shared_id, bytes);
        defer if (buffer != null)
            self.context.unregisterBlock(shared_id) catch @panic("Buddy disk command did not return the shared block");
        self.request_id +%= 1;
        const reply = try self.context.exchange(.{
            .target = ipc.Program.disk,
            .kind = kind,
            .block_id = if (buffer != null) shared_id else 0,
            .length = length,
            .aux = lba,
            .request_id = self.request_id,
        }, ipc.Kind.disk_complete, 4_000_000);
        if (reply.status != 0 or reply.flags & ipc.delivery_error != 0) return error.DiskOperation;
        return reply;
    }
};
