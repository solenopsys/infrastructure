//! Contracts shared by Revolution and independently built programs.
pub const version: u16 = 1;
pub const hal = @import("hal.zig");
pub const owner = @import("owner.zig");
pub const reactor = @import("reactor.zig");
pub const ipc = @import("ipc.zig");

pub const Error = error{ Unsupported, InvalidConfiguration, UnknownSet, AccessDenied, QueueFull, Busy };
pub const Status = enum(u32) { ok, unsupported, invalid_configuration, unknown_set, access_denied, queue_full, busy };

pub const rutine_set = struct {
    pub const Id = u16;
    pub const Isolation = enum(u8) { trusted, hardware };
    /// Owner event with source 0, delivered before a member handles its inbox.
    pub const started: u16 = 0x7100;
    pub const Flags = packed struct(u16) {
        autostart: bool = false,
        manages_sets: bool = false,
        notify_start: bool = false,
        reserved: u13 = 0,
    };
    pub const Member = extern struct {
        endpoint: rutine.Endpoint = 0,
        flags: Flags = .{},
    };

    /// An Owner-resolved executable block and its RutineSet membership.
    /// A zero set ID denotes a legacy manifest with one set per endpoint.
    pub const Image = extern struct {
        entry: rutine.LegacyEntry,
        member: Member,
        set_id: Id = 0,
    };
};

pub const rutine = struct {
    pub const Endpoint = ipc.ProgramId;
    pub const LegacyEntry = *const fn ([*]u8, usize) callconv(.c) usize;

    /// Trusted native routine call. The context token is valid for this call only.
    pub const Call = extern struct {
        abi_version: u16 = version,
        byte_size: u16 = @sizeOf(Call),
        endpoint: Endpoint,
        reserved: u16 = 0,
        token: *anyopaque,
        operations: *const Operations,
        message: ipc.Message,

        pub fn valid(self: *const Call) bool {
            return self.abi_version == version and self.byte_size == @sizeOf(Call) and
                self.endpoint != 0 and self.reserved == 0;
        }
    };

    comptime {
        if (@sizeOf(usize) == 8 and (@sizeOf(Call) != 64 or @offsetOf(Call, "message") != 24 or
            @sizeOf(Operations) != 48)) @compileError("Revolution routine call v1 layout changed");
    }

    pub const Operations = extern struct {
        send: *const fn (*anyopaque, *const ipc.Message) callconv(.c) Status,
        lifecycle: *const fn (*anyopaque, owner.Lifecycle, rutine_set.Id) callconv(.c) Status,
        is_running: *const fn (*anyopaque, rutine_set.Id) callconv(.c) bool,
        register_block: *const fn (*anyopaque, ipc.BlockId, [*]u8, u32) callconv(.c) Status,
        block: *const fn (*anyopaque, *const ipc.Message) callconv(.c) ?[*]u8,
        state: *const fn (*anyopaque) callconv(.c) *anyopaque,
    };
};

pub fn asError(status: Status) Error!void {
    return switch (status) {
        .ok => {},
        .unsupported => error.Unsupported,
        .invalid_configuration => error.InvalidConfiguration,
        .unknown_set => error.UnknownSet,
        .access_denied => error.AccessDenied,
        .queue_full => error.QueueFull,
        .busy => error.Busy,
    };
}

pub fn asStatus(result: Error!void) Status {
    result catch |err| return switch (err) {
        error.Unsupported => .unsupported,
        error.InvalidConfiguration => .invalid_configuration,
        error.UnknownSet => .unknown_set,
        error.AccessDenied => .access_denied,
        error.QueueFull => .queue_full,
        error.Busy => .busy,
    };
    return .ok;
}

/// Source-level disk service used by cooperative storage clients. Offsets and
/// lengths are bytes; the implementation defines the required sector alignment.
pub const storage = struct {
    pub const BlockLayout = struct { buddy_offset: u64, legacy_base: u64, legacy_size: u64 };

    pub const kib: usize = 1024;
    pub const mib: usize = 1024 * kib;

    pub const min_block_size: usize = 4 * kib;
    pub const max_block_size: usize = 1 * mib;
    pub const max_size_class: u8 = @intCast(@ctz(max_block_size / min_block_size));

    comptime {
        if (@popCount(min_block_size) != 1) @compileError("min_block_size must be a power of two");
        if (@popCount(max_block_size) != 1) @compileError("max_block_size must be a power of two");
        if (max_block_size < min_block_size) @compileError("max_block_size must be >= min_block_size");
    }

    pub const group_limit = 8;
    pub const VerifiedGroup = struct {
        count: usize = 0,
        classes: [group_limit]u8 = undefined,
        hashes: [group_limit][32]u8 = undefined,
    };

    pub const BlockStore = struct {
        /// Trusted owner only. Bytes are concatenated in descriptor order,
        /// prehashed by Mosaic and borrowed until this synchronous call returns.
        put_verified: ?*const fn (*anyopaque, *const VerifiedGroup, []const u8) anyerror!void = null,
        context: *anyopaque,
        get: *const fn (*anyopaque, [32]u8, *[min_block_size]u8) anyerror!void,
        put: *const fn (*anyopaque, [32]u8, *const [min_block_size]u8) anyerror!void,
        get_var: ?*const fn (*anyopaque, [32]u8, []u8) anyerror!void = null,
        put_var: ?*const fn (*anyopaque, [32]u8, []const u8) anyerror!void = null,
    };

    pub const WriteOp = struct {
        offset: u64,
        bytes: []const u8,
    };

    pub const SectorDevice = struct {
        context: *anyopaque,
        read: *const fn (*anyopaque, u64, []u8) anyerror!void,
        write: *const fn (*anyopaque, u64, []const u8) anyerror!void,
        flush: *const fn (*anyopaque) anyerror!void,
        /// Optional pipelined multi-write DMA submission (queues all ops into the
        /// hardware DMA ring with a single doorbell kick before awaiting completions).
        write_batch: ?*const fn (*anyopaque, []const WriteOp) anyerror!void = null,

        pub fn writeMany(self: SectorDevice, ops: []const WriteOp) anyerror!void {
            if (self.write_batch) |batch_fn| return batch_fn(self.context, ops);
            for (ops) |op| try self.write(self.context, op.offset, op.bytes);
        }
    };
};
