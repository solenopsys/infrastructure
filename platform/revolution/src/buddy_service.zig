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
        if (message.kind != ipc.Kind.buddy_put and message.kind != ipc.Kind.buddy_get) return error.Unsupported;
        const bytes = self.context.block(message) orelse return error.InvalidBlockSize;
        if (bytes.len < 32 + 4096 or bytes.len > 32 + 1024 * 1024 or
            !std.math.isPowerOfTwo(bytes.len - 32)) return error.InvalidBlockSize;
        const digest = bytes[0..32];
        const payload = bytes[32..];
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
            }, size);
        }
        const store = &self.store.?;
        switch (message.kind) {
            ipc.Kind.buddy_put => {
                const hash = try store.put(payload);
                try store.flush();
                digest.* = hash;
            },
            ipc.Kind.buddy_get => {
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
