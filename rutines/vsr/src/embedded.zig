//! Transport and block-device interfaces for an application replica in a cooperative runtime.
const std = @import("std");
const vsr = @import("core.zig");
const constants = vsr.constants;
const MessagePool = vsr.message_pool.MessagePool;
const Message = MessagePool.Message;
const MessageBuffer = vsr.message_buffer.MessageBuffer;

pub const Device = struct {
    context: *anyopaque,
    read: *const fn (*anyopaque, u64, []u8) anyerror!void,
    write: *const fn (*anyopaque, u64, []const u8) anyerror!void,
    flush: *const fn (*anyopaque) anyerror!void,
};

pub const Storage = struct {
    pub const storage_size_min = std.mem.alignForward(
        u64,
        vsr.superblock.protocol_storage_size_min,
        constants.block_size,
    );
    pub const synchronicity = enum { always_synchronous, always_asynchronous }.always_asynchronous;
    pub const Read = struct {
        callback: *const fn (*Read) void,
        offset: u64,
        buffer: []u8,
    };
    pub const Write = struct {
        callback: *const fn (*Write) void,
        region: vsr.StorageRegion,
        offset: u64,
        buffer: []const u8,
    };
    pub const Flush = struct { callback: *const fn (*Flush) void };
    pub const NextTickSource = enum { lsm, vsr };
    pub const NextTick = struct {
        callback: *const fn (*NextTick) void,
        source: NextTickSource,
    };
    const Operation = union(enum) {
        read: *Read,
        write: *Write,
        flush: *Flush,
        callback: *NextTick,
    };

    device: Device,
    size: u64,
    pending: vsr.stdx.RingBufferType(Operation, .{ .array = constants.journal_slot_count + 128 }) = .init(),

    fn span(self: *const Storage, region: vsr.StorageRegion, relative: u64, length: usize) u64 {
        const headers = vsr.superblock.superblock_zone_size;
        const prepares = headers + constants.journal_size_headers;
        const replies = prepares + constants.journal_size_prepares;
        const begin: u64, const end: u64 = switch (region) {
            .superblock => .{ 0, headers },
            .wal_headers => .{ headers, prepares },
            .wal_prepares => .{ prepares, replies },
            .client_replies => .{ replies, replies + constants.client_replies_size },
            .grid => .{ storage_size_min, self.size },
        };
        std.debug.assert(relative % constants.sector_size == 0);
        std.debug.assert(length > 0 and length % constants.sector_size == 0);
        if (end > self.size or begin > end or relative > end - begin or length > end - begin - relative)
            vsr.fatal(.no_space_left, "embedded storage request exceeds the {s} region", .{@tagName(region)});
        return begin + relative;
    }

    fn enqueue(self: *Storage, op: Operation) void {
        if (self.pending.full()) @panic("VSR storage queue capacity exceeded");
        self.pending.push_assume_capacity(op);
    }

    pub fn read_sectors(self: *Storage, callback: *const fn (*Read) void, op: *Read, buffer: []u8, region: vsr.StorageRegion, relative: u64) void {
        const start = self.span(region, relative, buffer.len);
        op.* = .{ .callback = callback, .offset = start, .buffer = buffer };
        self.enqueue(.{ .read = op });
    }

    pub fn write_sectors(self: *Storage, callback: *const fn (*Write) void, op: *Write, buffer: []const u8, region: vsr.StorageRegion, relative: u64) void {
        const start = self.span(region, relative, buffer.len);
        op.* = .{ .callback = callback, .region = region, .offset = start, .buffer = buffer };
        self.enqueue(.{ .write = op });
    }

    pub fn flush_sectors(self: *Storage, callback: *const fn (*Flush) void, op: *Flush) void {
        op.* = .{ .callback = callback };
        self.enqueue(.{ .flush = op });
    }

    pub fn on_next_tick(self: *Storage, source: NextTickSource, callback: *const fn (*NextTick) void, op: *NextTick) void {
        op.* = .{ .callback = callback, .source = source };
        self.enqueue(.{ .callback = op });
    }

    pub fn reset_next_tick_lsm(self: *Storage) void {
        const count = self.pending.count;
        for (0..count) |_| {
            const op = self.pending.pop().?;
            if (op != .callback or op.callback.source != .lsm) self.enqueue(op);
        }
    }

    pub fn run(self: *Storage) void {
        const op = self.pending.pop() orelse return;
        switch (op) {
            .read => |read| {
                self.device.read(self.device.context, read.offset, read.buffer) catch @panic("VSR disk read failed");
                read.callback(read);
            },
            .write => |write| {
                self.device.write(self.device.context, write.offset, write.buffer) catch @panic("VSR disk write failed");
                // A replica can acknowledge the WAL after this callback.
                if (write.region != .grid)
                    self.device.flush(self.device.context) catch @panic("VSR disk flush failed");
                write.callback(write);
            },
            .flush => |flush| {
                self.device.flush(self.device.context) catch @panic("VSR disk flush failed");
                flush.callback(flush);
            },
            .callback => |next| next.callback(next),
        }
    }
};

pub const Transport = struct {
    pub const Destination = union(enum) { replica: u8, client: u128 };
    pub const Options = struct {
        context: *anyopaque,
        send: *const fn (*anyopaque, Destination, []const u8) void,
    };

    pool: *MessagePool,
    options: Options,
    receive_callback: *const fn (*Transport, *MessageBuffer) void,

    pub fn init(_: std.mem.Allocator, _: anytype, pool: *MessagePool, receive_callback: *const fn (*Transport, *MessageBuffer) void, options: Options) !Transport {
        return .{ .pool = pool, .options = options, .receive_callback = receive_callback };
    }
    /// Deliver one framed message. VSR validates the embedded header and body.
    pub fn receive(self: *Transport, bytes: []const u8) void {
        if (bytes.len < @sizeOf(vsr.Header) or bytes.len > constants.message_size_max) return;
        var buffer = MessageBuffer.init(self.pool);
        defer buffer.deinit(self.pool);
        @memcpy(buffer.recv_slice()[0..bytes.len], bytes);
        buffer.recv_advance(@intCast(bytes.len));
        if (buffer.invalid == null) self.receive_callback(self, &buffer);
    }
    pub fn get_message(self: *Transport, comptime command: ?vsr.Command) MessagePool.GetMessageType(command) {
        return self.pool.get_message(command);
    }
    pub fn unref(self: *Transport, message: anytype) void {
        self.pool.unref(message);
    }
    pub fn send_message_to_replica(self: *Transport, destination: u8, message: *Message) void {
        self.options.send(self.options.context, .{ .replica = destination }, message.buffer[0..message.header.size]);
    }
    pub fn send_message_to_client(self: *Transport, destination: u128, message: *Message) void {
        self.options.send(self.options.context, .{ .client = destination }, message.buffer[0..message.header.size]);
    }
    pub fn listen(_: *Transport) !void {}
    pub fn resume_needed(_: *Transport) bool {
        return false;
    }
    pub fn resume_receive(_: *Transport) void {}
    pub fn tick(_: *Transport) void {}
    pub fn tick_client(_: *Transport) void {}
    pub fn trace_gauge(_: *Transport) void {}
    pub fn shutdown(_: *Transport) void {}
    pub fn shutdown_complete(_: *const Transport) bool {
        return true;
    }
    pub fn deinit(_: *Transport, _: std.mem.Allocator) void {}
};

pub const StateMachine = vsr.application_state_machine.Type(
    constants.vsr_operations_reserved,
    vsr.application_operation_id,
    constants.message_body_size_max,
    constants.cache_line_size,
);
pub const Replica = vsr.ReplicaType(
    StateMachine,
    vsr.application_snapshot.Type(StateMachine, Storage, vsr.ApplicationCheckpoint),
    Transport,
    Storage,
    vsr.durable_storage.NoopAOF,
    vsr.durable_log.TigerBeetleStorageType,
    vsr.durable_log.JournalType,
    vsr.ApplicationCheckpoint,
);
pub const Client = vsr.ClientType(StateMachine.Operation, Transport, vsr.ApplicationCheckpoint);

pub fn request(client: *Client, callback: Client.Request.Callback, context: u128, bytes: []const u8) !void {
    if (client.request_inflight != null or client.batch_size_limit == null) return error.ClientBusy;
    if (bytes.len == 0 or bytes.len > client.batch_size_limit.?) return error.InvalidRequestSize;
    const message = client.get_message().build(.request);
    message.header.* = .{
        .client = client.id,
        .cluster = client.cluster,
        .command = .request,
        .release = client.release,
        .operation = @fromBackingInt(vsr.application_operation_id),
        .size = @intCast(@sizeOf(vsr.Header) + bytes.len),
        .request = 0,
        .previous_request_latency = 0,
    };
    @memcpy(message.body_used(), bytes);
    client.raw_request(callback, context, message);
}

pub const Node = struct {
    pub const release = constants.config.process.release;
    pub const Options = struct {
        cluster: u128,
        index: u8,
        count: u8,
        nonce: u128,
        format: bool,
        storage: Storage,
        clock: vsr.stdx.Time,
        transport: Transport.Options,
        application: vsr.application.StateMachine,
    };

    storage: Storage,
    pool: MessagePool,
    tracer: vsr.trace.Tracer,
    replica: Replica,

    pub fn open(self: *Node, allocator: std.mem.Allocator, options: Options) !void {
        if (options.count == 0 or options.count > constants.replicas_max or options.index >= options.count or
            options.nonce == 0 or options.storage.size < Storage.storage_size_min or
            options.storage.size > constants.storage_size_limit_max or
            options.storage.size % constants.sector_size != 0)
            return error.InvalidReplicaOptions;
        self.storage = options.storage;
        if (options.format) try vsr.format(Storage, allocator, &self.storage, .{
            .cluster = options.cluster,
            .replica = options.index,
            .replica_count = options.count,
            .release = release,
            .view = null,
        });
        self.pool = try MessagePool.init(allocator, .{ .replica = .{
            .members_count = options.count,
            .pipeline_requests_limit = 0,
            .message_bus = .testing,
        } });
        errdefer self.pool.deinit(allocator);
        self.tracer = try vsr.trace.Tracer.init(allocator, options.clock, .unknown, .{ .log_trace = false });
        errdefer self.tracer.deinit(allocator);
        try self.replica.open(allocator, options.clock, &self.storage, &self.pool, .{
            .node_count = options.count,
            .pipeline_requests_limit = 0,
            .storage_size_limit = self.storage.size,
            .random_nonce = options.nonce,
            .aof = null,
            .aof_recovery = false,
            .state_machine_options = .{
                .batch_size_limit = constants.message_body_size_max,
                .application = options.application,
            },
            .message_bus_options = options.transport,
            .tracer = &self.tracer,
            .release = release,
            .release_client_min = constants.config.process.release_client_min,
            .multiversion = .single_release(release),
        });
        errdefer self.replica.deinit(allocator);
        if (self.replica.cluster != options.cluster or self.replica.replica != options.index or
            self.replica.replica_count != options.count)
            return error.ReplicaIdentityMismatch;
    }

    pub fn deinit(self: *Node, allocator: std.mem.Allocator) void {
        self.replica.deinit(allocator);
        self.tracer.deinit(allocator);
        self.pool.deinit(allocator);
    }

    pub fn pumpStorage(self: *Node) void {
        // Process at most the queue that already existed at the start of the tick.
        const pending = self.storage.pending.count;
        for (0..pending) |_| self.storage.run();
    }

    pub fn tick(self: *Node) void {
        self.pumpStorage();
        self.replica.tick();
    }
};
