const std = @import("std");
const abi = @import("revolution-abi");
comptime {
    abi.reactor.check(Core);
}
const Message = @import("message.zig").Message;
const Status = @import("message.zig").Status;
const Ring = @import("ring.zig").Ring;
const Registry = @import("region.zig").Registry;
const Supervisor = @import("supervisor.zig").Supervisor;
const ProcessId = @import("supervisor.zig").ProcessId;
const ProcessRights = @import("supervisor.zig").Rights;

pub const queue_capacity = 64;
pub const pending_capacity = 32;
pub const Core = struct {
    id: abi.reactor.Id,
    inbox: *Ring(queue_capacity),
    response_inbox: *Ring(queue_capacity),
    outbound: [4]*Ring(queue_capacity),
    regions: *Registry,
    supervisor: Supervisor,
    handler_processes: [4]ProcessId,
    pending: [pending_capacity]Task = @splat(.{ .message = .{} }),
    pending_len: usize = 0,
    cursor: usize = 0,
    wake_pending: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    completed: u64 = 0,
    responses_sent: u64 = 0,
    rejected: u64 = 0,

    const Task = struct { message: Message, process_id: ProcessId = 0, delay_left: u8 = 0 };

    pub fn init(id: abi.reactor.Id, inbox: *Ring(queue_capacity), response_inbox: *Ring(queue_capacity), outbound: [4]*Ring(queue_capacity), regions: *Registry) Core {
        var supervisor = Supervisor.init();
        var handler_processes: [4]ProcessId = undefined;
        for (&handler_processes) |*process_id| {
            process_id.* = supervisor.spawn(1, .{}, 1) catch unreachable;
        }
        return .{ .id = id, .inbox = inbox, .response_inbox = response_inbox, .outbound = outbound, .regions = regions, .supervisor = supervisor, .handler_processes = handler_processes };
    }

    /// Capability checked process-tree controls exposed by this reactor.
    pub fn spawnChild(self: *Core, parent: ProcessId, rights: ProcessRights, weight: u8) !ProcessId {
        return self.supervisor.spawn(parent, rights, weight);
    }

    pub fn setChildWeight(self: *Core, parent: ProcessId, child: ProcessId, weight: u8) !void {
        return self.supervisor.setWeight(parent, child, weight);
    }

    pub fn killChildTree(self: *Core, parent: ProcessId, child: ProcessId) !u32 {
        const killed = try self.supervisor.killSubtree(parent, child);
        var i: usize = 0;
        while (i < self.pending_len) {
            if (self.pending[i].process_id != 0 and !self.supervisor.isActive(self.pending[i].process_id)) {
                self.reply(self.pending[i].message, .process_stopped, 0);
                self.removeTask(i);
            } else i += 1;
        }
        return killed;
    }

    pub fn processTreeStats(self: *const Core, actor: ProcessId, process: ProcessId) !@import("supervisor.zig").Stats {
        return self.supervisor.stats(actor, process);
    }

    /// One bounded cooperative tick: drain available requests, then advance one task.
    pub fn step(self: *Core) void {
        while (self.inbox.pop()) |message| {
            if (message.handler_id < 1 or message.handler_id > self.handler_processes.len) {
                self.reply(message, .unknown_handler, 0);
                continue;
            }
            if (self.pending_len == pending_capacity) {
                self.reply(message, .queue_full, 0);
                continue;
            }
            const process_id = self.handler_processes[message.handler_id - 1];
            self.pending[self.pending_len] = .{ .message = message, .process_id = process_id, .delay_left = if (message.handler_id == 4) 2 else 0 };
            self.pending_len += 1;
        }
        if (self.pending_len == 0) {
            self.wake_pending.store(false, .release);
            // Close the publish/idle race: recheck after clearing the wake flag.
            if (!self.inbox.isEmpty()) self.wake_pending.store(true, .release);
            return;
        }
        var runnable: [pending_capacity]ProcessId = undefined;
        var runnable_len: usize = 0;
        for (self.pending[0..self.pending_len]) |pending_task| {
            if (pending_task.process_id == 0) continue;
            var known = false;
            for (runnable[0..runnable_len]) |pid| if (pid == pending_task.process_id) {
                known = true;
                break;
            };
            if (!known) {
                runnable[runnable_len] = pending_task.process_id;
                runnable_len += 1;
            }
        }
        const selected_process = self.supervisor.nextChild(1, runnable[0..runnable_len]);
        const index = self.findTaskFor(selected_process) orelse self.cursor % self.pending_len;
        var task = &self.pending[index];
        if (task.process_id != 0 and !self.supervisor.isActive(task.process_id)) {
            self.reply(task.message, .process_stopped, 0);
            self.removeTask(index);
            return;
        }
        if (task.message.handler_id == 4 and task.delay_left > 0) {
            task.delay_left -= 1;
            self.cursor = (index + 1) % self.pending_len;
            return;
        }
        const message = task.message;
        const value = self.dispatch(message) catch |err| {
            self.reply(message, statusFor(err), 0);
            self.removeTask(index);
            return;
        };
        self.reply(message, .ok, value);
        if (task.process_id != 0) self.supervisor.recordWork(task.process_id, 0, 1);
        self.removeTask(index);
        self.completed += 1;
    }

    fn findTaskFor(self: *const Core, process_id: ?ProcessId) ?usize {
        const pid = process_id orelse return null;
        for (self.pending[0..self.pending_len], 0..) |task, index| if (task.process_id == pid) return index;
        return null;
    }

    fn removeTask(self: *Core, index: usize) void {
        var i = index;
        while (i + 1 < self.pending_len) : (i += 1) self.pending[i] = self.pending[i + 1];
        self.pending_len -= 1;
        if (self.pending_len > 0) self.cursor = index % self.pending_len else self.cursor = 0;
    }

    fn dispatch(self: *Core, message: Message) !i64 {
        switch (message.handler_id) {
            1 => {
                const pair = @import("message.zig").getI64Pair(&message);
                return std.math.add(i64, pair[0], pair[1]) catch error.BadMessage;
            },
            2 => {
                const data = try self.regions.readRef(self.id, message);
                var checksum: u32 = 0;
                for (data) |byte| checksum = (checksum << 5) -% checksum +% byte;
                return checksum;
            },
            3 => {
                const source = try self.regions.readRef(self.id, message);
                const destination = try self.regions.writeRef(message.region_out_id, self.id, message.offset_out, message.length);
                @memcpy(destination, source);
                return message.length;
            },
            4 => return 4, // cooperative delay/yield probe
            else => return error.UnknownHandler,
        }
    }

    fn statusFor(err: anyerror) Status {
        return switch (err) {
            error.UnknownHandler => .unknown_handler,
            error.AccessDenied, error.WrongOwner => .access_denied,
            else => .bad_message,
        };
    }

    fn reply(self: *Core, request: Message, status: Status, value: i64) void {
        var response = Message{
            .request_id = request.request_id,
            .source_core = self.id,
            .target_core = request.source_core,
            .handler_id = request.handler_id,
            .opcode = request.opcode,
            .status = @backingInt(status),
        };
        @memcpy(response.payload[0..8], std.mem.asBytes(&value));
        const target = request.source_core;
        if (target < self.outbound.len) {
            if (self.outbound[target].push(response)) {
                self.responses_sent += 1;
            } else self.rejected += 1;
        } else if (self.response_inbox.push(response)) {
            self.responses_sent += 1;
        } else self.rejected += 1;
    }
};
