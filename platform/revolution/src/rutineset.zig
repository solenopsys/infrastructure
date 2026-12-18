pub const buddy_crypto = @import("buddy_crypto.zig");
pub const security = @import("security.zig");
test {
    _ = security;
    _ = buddy_crypto;
}
pub const hash_set = @import("hash_set.zig");
pub const domains = @import("domains.zig");
pub const memory_isolation = @import("memory_isolation.zig");
test {
    _ = domains;
    _ = memory_isolation;
}
const ipc = @import("ipc_abi");

pub const Message = ipc.Message;
pub const delivery_error = ipc.delivery_error;
const abi = @import("revolution-abi");
pub const Endpoint = abi.rutine.Endpoint;
pub const SetId = abi.rutine_set.Id;
pub const Isolation = abi.rutine_set.Isolation;
pub const Error = abi.Error;
pub const NativeImage = abi.rutine_set.Image;
pub const started = abi.rutine_set.started;

comptime {
    abi.owner.check(Runtime);
}

pub const Routine = struct {
    endpoint: Endpoint,
    handle: *const fn (Context, Message) Error!void,
    native_entry: ?abi.rutine.LegacyEntry = null,
    manages_sets: bool = false,
    notify_start: bool = false,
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

    pub fn unregisterBlock(self: Context, id: ipc.BlockId) Error!void {
        if (self.native != null) return error.Unsupported;
        if (!ipc.unregisterBlock(&self.runtime.bus, id, self.routine.endpoint)) return error.InvalidConfiguration;
    }

    /// Drive one dependency while a trusted, linked routine holds a stack.
    /// Replies for other requests remain queued, and the caller is never reentered.
    pub fn exchange(self: Context, request: Message, reply_kind: u16, budget: usize) Error!Message {
        if (self.native != null or request.target == self.routine.endpoint) return error.Unsupported;
        const owner = self.runtime;
        const peer = owner.findRoutine(request.target) orelse return error.InvalidConfiguration;
        if (peer.native_entry == null) return error.InvalidConfiguration;
        try self.send(request);
        for (0..budget) |_| {
            ipc.dispatch(&owner.bus, ipc.queue_capacity);
            if (ipc.receiveReply(&owner.bus, self.routine.endpoint, request.target, request.request_id, reply_kind)) |reply|
                return reply;
            if (owner.bus.submissions.hasRoom()) {
                if (ipc.receive(&owner.bus, request.target)) |message| {
                    peer.handle(.{ .runtime = owner, .routine = peer }, message) catch
                        @panic("Owner dependency failed while handling a shared block");
                }
            }
        }
        // The device may still own a DMA buffer borrowed from the caller.
        @panic("Owner dependency did not return its shared block");
    }

    /// Pipelined multi-request exchange with a native driver routine (e.g. multi-slot DMA).
    /// Submits all requests into the driver's DMA queue before awaiting all completions.
    pub fn exchangeBatch(self: Context, target: ipc.ProgramId, requests: []const Message, reply_kind: u16, budget: usize) Error!bool {
        if (self.native != null or target == self.routine.endpoint) return error.Unsupported;
        if (requests.len == 0) return true;
        const owner = self.runtime;
        const peer = owner.findRoutine(target) orelse return error.InvalidConfiguration;
        if (peer.native_entry == null) return error.InvalidConfiguration;
        for (requests) |req| try self.send(req);
        var completed: usize = 0;
        var ok = true;
        for (0..budget) |_| {
            ipc.dispatch(&owner.bus, ipc.queue_capacity);
            while (ipc.receive(&owner.bus, self.routine.endpoint)) |reply| {
                if (reply.source == target and reply.kind == reply_kind) {
                    if (reply.status != 0 or reply.flags & ipc.delivery_error != 0) ok = false;
                    completed += 1;
                }
            }
            if (completed >= requests.len) return ok;
            // Drain all queued requests/polls into the driver in one burst so its DMA ring fills.
            while (owner.bus.submissions.hasRoom()) {
                const message = ipc.receive(&owner.bus, target) orelse break;
                peer.handle(.{ .runtime = owner, .routine = peer }, message) catch
                    @panic("Owner dependency failed while handling a batched shared block");
            }
        }
        @panic("Owner dependency did not return its batched shared blocks");
    }

    pub fn start(self: Context, id: SetId) Error!void {
        if (self.native) |call| return abi.asError(call.operations.lifecycle(call.token, .start, id));
        if (!self.routine.manages_sets) return error.AccessDenied;
        try self.runtime.start(id);
    }

    pub fn stop(self: Context, id: SetId) Error!void {
        if (self.native) |call| return abi.asError(call.operations.lifecycle(call.token, .stop, id));
        if (!self.routine.manages_sets) return error.AccessDenied;
        try self.runtime.stop(id);
    }

    pub fn isRunning(self: Context, id: SetId) bool {
        if (self.native) |call| return call.operations.is_running(call.token, id);
        return self.runtime.isRunning(id);
    }
};

fn nativeHandler(context: Context, message: Message) Error!void {
    try invokeNative(context, context.routine.native_entry orelse return error.InvalidConfiguration, message);
}

/// The node-local Owner catalog and cooperative executor for trusted routines.
/// Keep the Runtime at a stable address after installing its first set.
pub const Runtime = struct {
    bus: ipc.RouterBus = .{},
    sets: [ipc.mailbox_count]RutineSet = undefined,
    routines: [ipc.mailbox_count]Routine = undefined,
    set_count: usize = 0,
    routine_count: usize = 0,
    first_member: [ipc.mailbox_count]usize = undefined,
    start_pending: [ipc.mailbox_count]bool = @splat(false),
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
        const count = @min(self.set_count, output.len);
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
        if (isolation == .hardware) return error.Unsupported;
        try validateSets(&.{}, &.{}, sets);
        self.* = .{ .user_data = user_data };
        try self.addSets(sets);
    }

    /// Install additional sets in a live Owner. The Owner copies descriptors
    /// and can start or stop each set independently of the catalog caller.
    pub fn install(self: *Runtime, sets: []const RutineSet) Error!void {
        try validateSets(self.sets[0..self.set_count], self.routines[0..self.routine_count], sets);
        try self.addSets(sets);
    }

    /// Install an entire loaded native catalog, grouping members by set ID.
    /// The executable blocks must remain mapped while the sets are installed.
    pub fn installImages(self: *Runtime, images: []const NativeImage) Error!void {
        if (images.len > ipc.mailbox_count) return error.InvalidConfiguration;
        var sets: [ipc.mailbox_count]RutineSet = undefined;
        var routines: [ipc.mailbox_count]Routine = undefined;
        var set_count: usize = 0;
        var next: usize = 0;
        for (images) |image| {
            const id = imageId(image);
            for (sets[0..set_count]) |set| {
                if (set.id == id) break;
            } else {
                const first = next;
                for (images) |member| {
                    if (imageId(member) != id) continue;
                    if (member.member.flags.reserved != 0 or
                        member.member.flags.autostart != image.member.flags.autostart)
                        return error.InvalidConfiguration;
                    routines[next] = .{
                        .endpoint = member.member.endpoint,
                        .handle = nativeHandler,
                        .native_entry = member.entry,
                        .manages_sets = member.member.flags.manages_sets,
                        .notify_start = member.member.flags.notify_start,
                    };
                    next += 1;
                }
                sets[set_count] = .{
                    .id = id,
                    .routines = routines[first..next],
                    .autostart = image.member.flags.autostart,
                };
                set_count += 1;
            }
        }
        try self.install(sets[0..set_count]);
    }

    fn imageId(image: NativeImage) SetId {
        return if (image.set_id == 0) image.member.endpoint else image.set_id;
    }

    fn validateSets(existing: []const RutineSet, routines: []const Routine, incoming: []const RutineSet) Error!void {
        if (incoming.len > ipc.mailbox_count - existing.len) return error.InvalidConfiguration;
        var endpoints: [ipc.mailbox_count]Endpoint = undefined;
        var count: usize = 0;
        for (routines) |routine| {
            endpoints[count] = routine.endpoint;
            count += 1;
        }
        for (incoming, 0..) |set, index| {
            if (set.id == 0 or set.routines.len == 0) return error.InvalidConfiguration;
            for (existing) |previous| {
                if (previous.id == set.id) return error.InvalidConfiguration;
            }
            for (incoming[0..index]) |previous| {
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
    }

    fn addSets(self: *Runtime, sets: []const RutineSet) Error!void {
        for (sets) |set| {
            const copied = self.routines[self.routine_count..][0..set.routines.len];
            @memcpy(copied, set.routines);
            self.first_member[self.set_count] = self.routine_count;
            self.sets[self.set_count] = .{ .id = set.id, .routines = copied, .autostart = set.autostart };
            self.routine_count += set.routines.len;
            self.set_count += 1;
        }
        for (sets) |set| {
            if (set.autostart) try self.start(set.id);
        }
    }

    pub fn findRoutine(self: *const Runtime, endpoint: Endpoint) ?*const Routine {
        for (self.routines[0..self.routine_count]) |*member| {
            if (member.endpoint == endpoint) return member;
        }
        return null;
    }

    pub fn start(self: *Runtime, id: SetId) Error!void {
        for (self.sets[0..self.set_count], 0..) |set, index| {
            if (set.id != id) continue;
            if (self.running[index]) return;
            const pending = self.start_pending[self.first_member[index]..][0..set.routines.len];
            for (set.routines, pending) |routine, *notify| {
                if (!ipc.register(&self.bus, routine.endpoint)) unreachable;
                notify.* = routine.notify_start;
            }
            self.running[index] = true;
            return;
        }
        return error.UnknownSet;
    }

    pub const default_batch_budget: usize = 32;

    pub fn tick(self: *Runtime) Error!void {
        ipc.dispatch(&self.bus, ipc.queue_capacity);
        for (self.sets[0..self.set_count], 0..) |set, index| {
            if (!self.running[index]) continue;
            const pending = self.start_pending[self.first_member[index]..][0..set.routines.len];
            for (set.routines, pending) |*routine, *notify| {
                if (!self.bus.submissions.hasRoom()) return;
                const message = if (notify.*) blk: {
                    notify.* = false;
                    break :blk Message{ .kind = started, .target = routine.endpoint };
                } else ipc.receive(&self.bus, routine.endpoint) orelse continue;
                const before = if (self.counter) |counter| counter() else 0;
                const result = routine.handle(.{ .runtime = self, .routine = routine }, message);
                if (self.counter) |counter| self.handler_ticks[index] +%= counter() -% before;
                self.handled[index] +%= 1;
                try result;
            }
        }
    }

    /// Batched work-conserving drain: dispatches and processes up to `budget` messages
    /// across active routines in one reactor pass, returning the count of messages handled.
    pub fn tickBatch(self: *Runtime, budget: usize) Error!usize {
        var total_handled: usize = 0;
        while (total_handled < budget) {
            ipc.dispatch(&self.bus, ipc.queue_capacity);
            var round_handled: usize = 0;
            for (self.sets[0..self.set_count], 0..) |set, index| {
                if (!self.running[index]) continue;
                const pending = self.start_pending[self.first_member[index]..][0..set.routines.len];
                for (set.routines, pending) |*routine, *notify| {
                    if (total_handled >= budget or !self.bus.submissions.hasRoom()) return total_handled;
                    const message = if (notify.*) blk: {
                        notify.* = false;
                        break :blk Message{ .kind = started, .target = routine.endpoint };
                    } else ipc.receive(&self.bus, routine.endpoint) orelse continue;
                    const before = if (self.counter) |counter| counter() else 0;
                    const result = routine.handle(.{ .runtime = self, .routine = routine }, message);
                    if (self.counter) |counter| self.handler_ticks[index] +%= counter() -% before;
                    self.handled[index] +%= 1;
                    round_handled += 1;
                    total_handled += 1;
                    try result;
                }
            }
            if (round_handled == 0) break;
        }
        return total_handled;
    }

    pub fn isRunning(self: *const Runtime, id: SetId) bool {
        for (self.sets[0..self.set_count], 0..) |set, index| {
            if (set.id == id) return self.running[index];
        }
        return false;
    }

    pub fn stop(self: *Runtime, id: SetId) Error!void {
        for (self.sets[0..self.set_count], 0..) |set, index| {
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

/// Shared entry adapter for native programs built against the routine ABI.
pub fn dispatchNative(memory: [*]u8, capacity: usize, handler: *const fn (Context, Message) Error!void) usize {
    if (capacity != @sizeOf(abi.rutine.Call) or @intFromPtr(memory) % @alignOf(abi.rutine.Call) != 0) return 0;
    const call: *const abi.rutine.Call = @ptrCast(@alignCast(memory));
    if (!call.valid()) return 0;
    const routine: Routine = .{ .endpoint = call.endpoint, .handle = handler };
    handler(.{ .routine = &routine, .native = call }, call.message) catch return 0;
    return 1;
}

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

fn testNativeRoutine(memory: [*]u8, size: usize) callconv(.c) usize {
    if (size != @sizeOf(abi.rutine.Call)) return 0;
    const call: *const abi.rutine.Call = @ptrCast(@alignCast(memory));
    if (!call.valid()) return 0;
    const handled: *u32 = @ptrCast(@alignCast(call.operations.state(call.token)));
    handled.* += if (call.message.kind == started and call.message.source == 0) 10 else 1;
    return 1;
}

test "Owner installs native sets atomically and runs multiple members under one set ID" {
    const testing = @import("std").testing;
    var handled: u32 = 0;
    var owner: Runtime = .{};
    try owner.init(&.{}, .trusted, &handled);
    const members = [_]NativeImage{
        .{ .entry = testNativeRoutine, .member = .{ .endpoint = 31, .flags = .{ .notify_start = true } }, .set_id = 50 },
        .{ .entry = testNativeRoutine, .member = .{ .endpoint = 32, .flags = .{ .notify_start = true } }, .set_id = 50 },
    };
    const conflicting: NativeImage = .{ .entry = testNativeRoutine, .member = .{ .endpoint = 31 }, .set_id = 51 };
    try testing.expectError(error.InvalidConfiguration, owner.installImages(&(members ++ .{conflicting})));
    try testing.expectError(error.UnknownSet, owner.start(50));

    try owner.installImages(&members);
    try testing.expect(!owner.isRunning(50));
    try owner.start(50);
    try owner.start(50);
    try testing.expect(owner.isRunning(50));
    const first: Context = .{ .runtime = &owner, .routine = owner.findRoutine(31).? };
    try first.send(.{ .target = 31 });
    try first.send(.{ .target = 32 });
    try testing.expectError(error.Busy, owner.stop(50));
    try owner.tick();
    try testing.expectEqual(@as(u32, 20), handled);
    try owner.tick();
    try testing.expectEqual(@as(u32, 22), handled);
    // Verify tickBatch drains a burst of messages in a single reactor pass.
    try first.send(.{ .target = 31 });
    try first.send(.{ .target = 32 });
    try first.send(.{ .target = 31 });
    const drained = try owner.tickBatch(Runtime.default_batch_budget);
    try testing.expectEqual(@as(usize, 3), drained);
    try testing.expectEqual(@as(u32, 25), handled);
    try owner.stop(50);
    try owner.stop(50);
    try testing.expect(!owner.isRunning(50));
}
