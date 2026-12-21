//! Request/reply state machine over the host's existing message transport.
//! The host owns delivery, peer authentication and packet buffering.
const std = @import("std");
const root = @import("root.zig");
const Replica = @import("replica.zig").Replica;
const wal = @import("journal.zig");
const max_command = wal.payload_max - 18;
const request_header = 20;
const response_size = 29;
const request_magic = "VRQ1";
const response_magic = "VRP1";

pub const Messaging = struct {
    pub const Completion = struct { id: u128, operation: u64, accepted: bool };
    const Pending = struct { id: u128, len: usize, bytes: [max_command]u8 };
    const Waiter = struct { id: u128, operation: u64 };

    replica: *Replica,
    transport: root.Transport,
    pending: ?Pending = null,
    completion: ?Completion = null,
    waiters: [3]?Waiter = @splat(null),
    elapsed: u32 = 0,
    send_buffer: [request_header + max_command]u8 = undefined,

    pub fn init(replica: *Replica, transport: root.Transport) Messaging {
        return .{ .replica = replica, .transport = transport };
    }
    pub fn isFrame(bytes: []const u8) bool {
        return bytes.len >= 4 and (std.mem.eql(u8, bytes[0..4], request_magic) or std.mem.eql(u8, bytes[0..4], response_magic));
    }
    /// The caller supplies an identity that remains stable until completion.
    pub fn submit(self: *Messaging, id: u128, command: []const u8) !void {
        if (id == 0) return error.InvalidRequestId;
        if (self.pending != null or self.completion != null) return error.Busy;
        if (command.len > max_command) return error.CommandTooLarge;
        self.pending = .{ .id = id, .len = command.len, .bytes = undefined };
        @memcpy(self.pending.?.bytes[0..command.len], command);
        self.elapsed = 0;
    }
    pub fn take(self: *Messaging) ?Completion {
        const result = self.completion;
        self.completion = null;
        return result;
    }
    pub fn tick(self: *Messaging) !void {
        if (self.replica.node.role != .leader) self.waiters = @splat(null);
        if (self.replica.node.role == .leader) {
            for (&self.waiters, 0..) |*slot, peer| {
                const waiter = slot.* orelse continue;
                if (waiter.operation > self.replica.node.commit) continue;
                const accepted = self.replica.result(waiter.operation) orelse continue;
                var frame: [response_size]u8 = undefined;
                @memcpy(frame[0..4], response_magic);
                std.mem.writeInt(u128, frame[4..20], waiter.id, .little);
                std.mem.writeInt(u64, frame[20..28], waiter.operation, .little);
                frame[28] = @intFromBool(accepted);
                self.transport.send(self.transport.context, @intCast(peer), &frame);
                slot.* = null;
            }
        }
        if (self.pending) |*pending| {
            if (self.elapsed == 0) {
                const frame = &self.send_buffer;
                @memcpy(frame[0..4], request_magic);
                std.mem.writeInt(u128, frame[4..20], pending.id, .little);
                @memcpy(frame[request_header..][0..pending.len], pending.bytes[0..pending.len]);
                for (0..self.replica.node.membership.count) |peer| self.transport.send(self.transport.context, @intCast(peer), frame[0 .. request_header + pending.len]);
            }
            self.elapsed = (self.elapsed + 1) % 10;
        }
    }
    /// `from` is the authenticated member index supplied by Revolution.
    pub fn receive(self: *Messaging, from: u8, frame: []const u8) !void {
        if (from >= self.replica.node.membership.count or frame.len < 20) return error.InvalidFrame;
        const id = std.mem.readInt(u128, frame[4..20], .little);
        if (id == 0) return error.InvalidFrame;
        if (std.mem.eql(u8, frame[0..4], request_magic)) {
            if (frame.len > request_header + max_command) return error.InvalidFrame;
            if (self.replica.node.role != .leader) return;
            const op = try self.replica.proposeRequest(id, frame[request_header..]);
            self.waiters[from] = .{ .id = id, .operation = op };
        } else if (std.mem.eql(u8, frame[0..4], response_magic)) {
            if (frame.len != response_size or frame[28] > 1) return error.InvalidFrame;
            const op = std.mem.readInt(u64, frame[20..28], .little);
            if (op == 0) return error.InvalidFrame;
            if (self.pending) |*pending| if (pending.id == id) {
                self.pending = null;
                self.completion = .{ .id = id, .operation = op, .accepted = frame[28] == 1 };
            };
        } else return error.InvalidFrame;
    }
};

test "messaging validates submissions and frames" {
    const sector = wal.sector_size;
    const Dummy = struct {
        disk: [sector * 8]u8 = @splat(0),
        replica: Replica = undefined,
        sent: usize = 0,
        fn read(ctx: *anyopaque, off: u64, bytes: []u8) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            @memcpy(bytes, self.disk[@intCast(off)..][0..bytes.len]);
        }
        fn write(ctx: *anyopaque, off: u64, bytes: []const u8) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            @memcpy(self.disk[@intCast(off)..][0..bytes.len], bytes);
        }
        fn flush(_: *anyopaque) !void {}
        fn apply(_: *anyopaque, _: u64, _: []const u8) bool {
            return true;
        }
        fn restore(_: *anyopaque, _: u64) void {}
        fn send(ctx: *anyopaque, _: u8, _: []const u8) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.sent += 1;
        }
    };
    const dummy = try std.testing.allocator.create(Dummy);
    defer std.testing.allocator.destroy(dummy);
    dummy.* = .{};
    try dummy.replica.open(std.testing.allocator, .{
        .cluster = 1,
        .format = true,
        .membership = try root.Membership.init(1, 0),
        .device = .{ .context = dummy, .read = Dummy.read, .write = Dummy.write, .flush = Dummy.flush },
        .size = dummy.disk.len,
        .application = .{ .context = dummy, .apply = Dummy.apply, .restore_through = Dummy.restore },
        .transport = .{ .context = dummy, .send = Dummy.send },
        .applied = 0,
        .election_timeout = 2,
    });
    defer dummy.replica.deinit();

    const msg = try std.testing.allocator.create(Messaging);
    defer std.testing.allocator.destroy(msg);
    msg.* = Messaging.init(&dummy.replica, .{ .context = dummy, .send = Dummy.send });

    try std.testing.expectError(error.InvalidRequestId, msg.submit(0, "a"));
    try msg.submit(1, "a");
    try std.testing.expectError(error.Busy, msg.submit(2, "b"));
    try std.testing.expectError(error.InvalidFrame, msg.receive(0, "short"));
    try std.testing.expectError(error.InvalidFrame, msg.receive(1, "VRQ10123456789012345"));
    var bad_id: [20]u8 = @splat(0);
    @memcpy(bad_id[0..4], "VRQ1");
    try std.testing.expectError(error.InvalidFrame, msg.receive(0, &bad_id));
    var bad_op: [29]u8 = @splat(0);
    @memcpy(bad_op[0..4], "VRP1");
    bad_op[4] = 1;
    try std.testing.expectError(error.InvalidFrame, msg.receive(0, &bad_op));
    std.mem.writeInt(u64, bad_op[20..28], 1, .little);
    bad_op[28] = 2;
    try std.testing.expectError(error.InvalidFrame, msg.receive(0, &bad_op));
}
