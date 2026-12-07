const ipc = @import("ipc_abi");

pub const Message = ipc.Message;
pub const delivery_error = ipc.delivery_error;
const abi = @import("revolution-abi");
pub const Endpoint = abi.rutine.Endpoint;
pub const SetId = abi.rutine_set.Id;
pub const Isolation = abi.rutine_set.Isolation;
pub const Error = abi.Error;

comptime {
    abi.owner.check(Runtime);
}

pub const Routine = struct {
    endpoint: Endpoint,
    handle: *const fn (Context, Message) Error!void,
    manages_sets: bool = false,
    user_data: ?*anyopaque = null,
};

pub const RutineSet = struct {
    id: SetId,
    routines: []const Routine,
    autostart: bool = false,
};

pub const Context = struct {
    runtime: *Runtime = undefined,
    routine: *const Routine,
    native: ?*const abi.rutine.Call = null,

    pub fn data(self: Context, comptime T: type) *T {
        const pointer = if (self.native) |call| call.operations.state(call.token) else self.routine.user_data orelse self.runtime.user_data;
        return @ptrCast(@alignCast(pointer));
    }

    pub fn send(self: Context, message: Message) Error!void {
        if (self.native) |call| return abi.asError(call.operations.send(call.token, &message));
        var outgoing = message;
        outgoing.source = self.routine.endpoint;
        if (!ipc.send(&self.runtime.bus, outgoing)) return error.QueueFull;
    }

    pub fn registerBlock(self: Context, id: ipc.BlockId, bytes: []u8) error{InvalidBlock}!void {
        const length = @import("std").math.cast(u32, bytes.len) orelse return error.InvalidBlock;
        if (self.native) |call| {
            if (call.operations.register_block(call.token, id, bytes.ptr, length) != .ok) return error.InvalidBlock;
            return;
        }
        if (!ipc.registerBlock(&self.runtime.bus, id, self.routine.endpoint, bytes.ptr, length)) return error.InvalidBlock;
    }

    pub fn block(self: Context, message: Message) ?[]u8 {
        if (self.native) |call| {
            const pointer = call.operations.block(call.token, &message) orelse return null;
            return pointer[0..message.length];
        }
        return ipc.getBlock(&self.runtime.bus, message.block_id, self.routine.endpoint, message.offset, message.length);
    }

    pub fn start(self: Context, id: SetId) Error!void {
        if (!self.routine.manages_sets) return error.AccessDenied;
        if (self.native) |call| return abi.asError(call.operations.lifecycle(call.token, .start, id));
        try self.runtime.start(id);
    }

    pub fn stop(self: Context, id: SetId) Error!void {
        if (!self.routine.manages_sets) return error.AccessDenied;
        if (self.native) |call| return abi.asError(call.operations.lifecycle(call.token, .stop, id));
        try self.runtime.stop(id);
    }

    pub fn isRunning(self: Context, id: SetId) bool {
        if (self.native) |call| return call.operations.is_running(call.token, id);
        return self.runtime.isRunning(id);
    }
};

/// A single-node cooperative executor for statically linked, trusted callbacks.
pub const Runtime = struct {
    bus: ipc.RouterBus = .{},
    sets: []const RutineSet = &.{},
    running: [ipc.mailbox_count]bool = @splat(false),
    user_data: *anyopaque = undefined,
    counter: ?*const fn () u64 = null,
    handler_ticks: [ipc.mailbox_count]u64 = @splat(0),
    handled: [ipc.mailbox_count]u64 = @splat(0),

    pub const SetStats = struct {
        id: SetId,
        routine_count: u16,
        running: bool,
        handler_ticks: u64,
        handled: u64,
    };

    pub fn snapshot(self: *const Runtime, output: []SetStats) []SetStats {
        const count = @min(self.sets.len, output.len);
        for (self.sets[0..count], output[0..count], 0..) |set, *row, index| {
            row.* = .{
                .id = set.id,
                .routine_count = @intCast(set.routines.len),
                .running = self.running[index],
                .handler_ticks = self.handler_ticks[index],
                .handled = self.handled[index],
            };
        }
        return output[0..count];
    }

    pub fn init(self: *Runtime, sets: []const RutineSet, isolation: Isolation, user_data: *anyopaque) Error!void {
        // This executor still needs a user-mode context path, even on an MMU-capable host.
        if (isolation == .hardware) return error.Unsupported;
        if (sets.len > ipc.mailbox_count) return error.InvalidConfiguration;
        var endpoints: [ipc.mailbox_count]Endpoint = undefined;
        var count: usize = 0;
        for (sets, 0..) |set, index| {
            if (set.id == 0 or set.routines.len == 0) return error.InvalidConfiguration;
            for (sets[0..index]) |previous| {
                if (previous.id == set.id) return error.InvalidConfiguration;
            }
            for (set.routines) |routine| {
                if (count == endpoints.len or routine.endpoint == 0) return error.InvalidConfiguration;
                for (endpoints[0..count]) |endpoint| {
                    if (endpoint == routine.endpoint) return error.InvalidConfiguration;
                }
                endpoints[count] = routine.endpoint;
                count += 1;
            }
        }

        self.* = .{ .sets = sets, .user_data = user_data };
        for (sets) |set| {
            if (set.autostart) try self.start(set.id);
        }
    }

    pub fn start(self: *Runtime, id: SetId) Error!void {
        for (self.sets, 0..) |set, index| {
            if (set.id != id) continue;
            if (self.running[index]) return;
            for (set.routines) |routine| {
                if (!ipc.register(&self.bus, routine.endpoint)) unreachable;
            }
            self.running[index] = true;
            return;
        }
        return error.UnknownSet;
    }

    pub fn tick(self: *Runtime) Error!void {
        ipc.dispatch(&self.bus, ipc.queue_capacity);
        for (self.sets, 0..) |set, index| {
            if (!self.running[index]) continue;
            for (set.routines) |*routine| {
                if (!self.bus.submissions.hasRoom()) return;
                const message = ipc.receive(&self.bus, routine.endpoint) orelse continue;
                const before = if (self.counter) |counter| counter() else 0;
                const result = routine.handle(.{ .runtime = self, .routine = routine }, message);
                if (self.counter) |counter| self.handler_ticks[index] +%= counter() -% before;
                self.handled[index] +%= 1;
                try result;
            }
        }
    }

    pub fn isRunning(self: *const Runtime, id: SetId) bool {
        for (self.sets, 0..) |set, index| {
            if (set.id == id) return self.running[index];
        }
        return false;
    }

    pub fn stop(self: *Runtime, id: SetId) Error!void {
        for (self.sets, 0..) |set, index| {
            if (set.id != id) continue;
            if (!self.running[index]) return;
            for (set.routines) |routine| {
                for (&self.bus.blocks) |block| {
                    if (block.registered and block.owner == routine.endpoint) return error.Busy;
                }
                for (&self.bus.mailboxes) |mailbox| {
                    if (mailbox.registered and mailbox.program_id == routine.endpoint and
                        mailbox.inbox.head != mailbox.inbox.tail) return error.Busy;
                }
                const pending = &self.bus.submissions;
                var cursor = pending.head;
                while (cursor != pending.tail) : (cursor = (cursor + 1) % ipc.queue_capacity) {
                    const message = pending.messages[cursor];
                    if (message.target == routine.endpoint or message.source == routine.endpoint) return error.Busy;
                }
            }
            for (set.routines) |routine| for (&self.bus.mailboxes) |*mailbox| {
                if (mailbox.registered and mailbox.program_id == routine.endpoint) mailbox.* = .{};
            };
            self.running[index] = false;
            return;
        }
        return error.UnknownSet;
    }
};

/// Call an independently compiled, trusted MCB without exporting Runtime's layout.
pub fn invokeNative(context: Context, entry: abi.rutine.LegacyEntry, message: Message) Error!void {
    var caller = context;
    // Legacy PIC MCBs have no relocation table. Materialize function
    // addresses at the executing load address rather than in static data.
    var operations: abi.rutine.Operations = undefined;
    const slots: *volatile abi.rutine.Operations = &operations;
    slots.send = Native.send;
    slots.lifecycle = Native.lifecycle;
    slots.is_running = Native.isRunning;
    slots.register_block = Native.registerBlock;
    slots.block = Native.block;
    slots.state = Native.state;
    var call: abi.rutine.Call = .{
        .endpoint = context.routine.endpoint,
        .token = &caller,
        .operations = &operations,
        .message = message,
    };
    if (entry(@ptrCast(&call), @sizeOf(abi.rutine.Call)) != 1) return error.InvalidConfiguration;
}

const Native = struct {
    fn context(token: *anyopaque) *const Context {
        return @ptrCast(@alignCast(token));
    }

    fn send(token: *anyopaque, message: *const Message) callconv(.c) abi.Status {
        return abi.asStatus(context(token).send(message.*));
    }

    fn lifecycle(token: *anyopaque, action: abi.owner.Lifecycle, id: SetId) callconv(.c) abi.Status {
        return abi.asStatus(switch (action) {
            .start => context(token).start(id),
            .stop => context(token).stop(id),
        });
    }

    fn isRunning(token: *anyopaque, id: SetId) callconv(.c) bool {
        return context(token).isRunning(id);
    }

    fn registerBlock(token: *anyopaque, id: abi.ipc.BlockId, ptr: [*]u8, len: u32) callconv(.c) abi.Status {
        context(token).registerBlock(id, ptr[0..len]) catch return .invalid_configuration;
        return .ok;
    }

    fn block(token: *anyopaque, message: *const Message) callconv(.c) ?[*]u8 {
        const bytes = context(token).block(message.*) orelse return null;
        return bytes.ptr;
    }

    fn state(token: *anyopaque) callconv(.c) *anyopaque {
        const caller = context(token);
        return caller.routine.user_data orelse caller.runtime.user_data;
    }
};
