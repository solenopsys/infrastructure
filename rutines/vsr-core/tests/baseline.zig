//! Contract harness for the existing embedded engine. Disk and application
//! state survive stop/start; packets are copied and delivered asynchronously.
const std = @import("std");
const vsr = @import("vsr");
const embedded = vsr.embedded;
const allocator = std.testing.allocator;
const disk_size = embedded.Storage.storage_size_min + 1024 * 1024;
const tick_ns = vsr.constants.tick_ms * std.time.ns_per_ms;

pub const Harness = struct {
    const Packet = struct { source: ?u8, destination: embedded.Transport.Destination, bytes: []u8 };
    const Disk = struct {
        bytes: []u8,
        fn read(ctx: *anyopaque, offset: u64, out: []u8) !void {
            const self: *Disk = @ptrCast(@alignCast(ctx));
            @memcpy(out, self.bytes[@intCast(offset)..][0..out.len]);
        }
        fn write(ctx: *anyopaque, offset: u64, data: []const u8) !void {
            const self: *Disk = @ptrCast(@alignCast(ctx));
            @memcpy(self.bytes[@intCast(offset)..][0..data.len], data);
        }
        fn flush(_: *anyopaque) !void {}
    };
    const State = struct {
        applied: u64 = 0,
        count: usize = 0,
        values: [64]u8 = @splat(0),
        fn apply(ctx: ?*anyopaque, operation: u64, data: []const u8) bool {
            const self: *State = @ptrCast(@alignCast(ctx.?));
            if (data.len != 1) return false;
            if (operation <= self.applied) return true;
            if (self.count == self.values.len) return false;
            self.values[self.count] = data[0];
            self.count += 1;
            self.applied = operation;
            return true;
        }
        fn restore(_: ?*anyopaque, _: u64) void {}
    };
    const Node = struct {
        owner: *Harness = undefined,
        id: u8 = 0,
        arena: std.heap.ArenaAllocator = undefined,
        disk: Disk = undefined,
        state: State = .{},
        replica: embedded.Node = undefined,
        up: bool = false,
    };
    nodes: [3]Node = @splat(.{}),
    packets: std.ArrayList(Packet) = .empty,
    disorder: bool = false,
    loss: bool = false,
    packet_count: usize = 0,
    drop_client_reply: bool = false,
    crash_on_reply: bool = false,
    crashed_leader: ?usize = null,
    isolated: ?u8 = null,
    clock: vsr.stdx.TimeSim = .{ .resolution = tick_ns, .offset_type = .linear, .offset_coefficient_A = 0, .offset_coefficient_B = 0 },
    client: embedded.Client = undefined,
    pool: vsr.message_pool.MessagePool = undefined,
    now: u64 = 0,
    registered: bool = false,
    reply: u64 = 0,
    replied: bool = false,

    pub fn init(self: *Harness) !void {
        self.* = .{};
        self.pool = try vsr.message_pool.MessagePool.init(allocator, .client);
        self.client = try embedded.Client.init(allocator, self.clock.interface(), &self.pool, .{
            .cluster = 7,
            .id = 0x101,
            .replica_count = 3,
            .aof_recovery = false,
            .message_bus_options = .{ .context = self, .send = send },
        });
        for (0..3) |i| {
            self.nodes[i].disk = .{ .bytes = try allocator.alloc(u8, disk_size) };
            @memset(self.nodes[i].disk.bytes, 0);
            try self.start(i, true);
        }
        self.client.register(onRegistered, @intFromPtr(self));
        for (0..5000) |_| {
            if (self.registered) return;
            self.tick();
        }
        return error.RegisterTimeout;
    }
    pub fn start(self: *Harness, i: usize, format: bool) !void {
        const n = &self.nodes[i];
        n.owner = self;
        n.id = @intCast(i);
        n.arena = .init(allocator);
        errdefer n.arena.deinit();
        try n.replica.open(n.arena.allocator(), .{
            .storage = .{ .size = disk_size, .device = .{ .context = &n.disk, .read = Disk.read, .write = Disk.write, .flush = Disk.flush } },
            .format = format,
            .cluster = 7,
            .index = @intCast(i),
            .count = 3,
            .nonce = 10 + i + @as(u128, self.now),
            .clock = self.clock.interface(),
            .transport = .{ .context = n, .send = nodeSend },
            .application = .{ .context = &n.state, .apply = State.apply, .recovery_context = &n.state, .restore_through = State.restore },
        });
        n.up = true;
    }
    pub fn stop(self: *Harness, i: usize) void {
        if (!self.nodes[i].up) return;
        self.nodes[i].up = false;
        self.nodes[i].arena.deinit();
    }
    pub fn deinit(self: *Harness) void {
        for (0..3) |i| {
            self.stop(i);
            allocator.free(self.nodes[i].disk.bytes);
        }
        self.client.deinit(allocator);
        self.pool.deinit(allocator);
        for (self.packets.items) |p| allocator.free(p.bytes);
        self.packets.deinit(allocator);
    }
    fn send(ctx: *anyopaque, destination: embedded.Transport.Destination, bytes: []const u8) void {
        const self: *Harness = @ptrCast(@alignCast(ctx));
        self.enqueue(null, destination, bytes);
    }
    fn nodeSend(ctx: *anyopaque, destination: embedded.Transport.Destination, bytes: []const u8) void {
        const node: *Node = @ptrCast(@alignCast(ctx));
        node.owner.enqueue(node.id, destination, bytes);
    }
    fn enqueue(self: *Harness, source: ?u8, destination: embedded.Transport.Destination, bytes: []const u8) void {
        const copy = allocator.dupe(u8, bytes) catch @panic("allocation failed");
        self.packets.append(allocator, .{ .source = source, .destination = destination, .bytes = copy }) catch @panic("allocation failed");
    }
    fn tick(self: *Harness) void {
        self.now += 1;
        self.clock.tick();
        for (&self.nodes) |*n| if (n.up) {
            n.replica.tick();
        };
        self.client.tick();
        var packets = self.packets;
        self.packets = .empty;
        defer packets.deinit(allocator);
        for (0..packets.items.len) |offset| {
            const p = packets.items[if (self.disorder) packets.items.len - 1 - offset else offset];
            defer allocator.free(p.bytes);
            self.packet_count += 1;
            if (self.loss and self.packet_count % 3 == 0) continue;
            if (self.isolated) |isolated| if (p.source) |source| {
                if (p.destination == .replica and source != p.destination.replica and (source == isolated or p.destination.replica == isolated)) continue;
            };
            if (self.drop_client_reply and p.destination == .client) {
                self.drop_client_reply = false;
                if (self.crash_on_reply) {
                    self.crash_on_reply = false;
                    const leader = self.primary();
                    self.crashed_leader = leader;
                    self.stop(leader);
                }
                continue;
            }
            for (0..if (self.disorder) @as(usize, 2) else 1) |_| {
                switch (p.destination) {
                    .replica => |i| if (self.nodes[i].up) self.nodes[i].replica.replica.message_bus.receive(p.bytes),
                    .client => |id| if (id == self.client.id) self.client.message_bus.receive(p.bytes),
                }
            }
        }
    }
    pub fn submit(self: *Harness, value: u8) !u64 {
        return self.submitBytes(&.{value});
    }
    pub fn submitBytes(self: *Harness, bytes: []const u8) !u64 {
        self.reply = 0;
        self.replied = false;
        try embedded.request(&self.client, onReply, @intFromPtr(self), bytes);
        for (0..5000) |_| {
            self.tick();
            if (self.replied) return self.reply;
        }
        return error.CommitTimeout;
    }
    pub fn waitApplied(self: *Harness, count: usize) !void {
        for (0..5000) |_| {
            self.tick();
            var ready = true;
            for (&self.nodes) |*n| if (n.up and n.state.count < count) {
                ready = false;
            };
            if (ready) return;
        }
        return error.ApplyTimeout;
    }
    pub fn values(self: *Harness, i: usize) []const u8 {
        const state = &self.nodes[i].state;
        return state.values[0..state.count];
    }
    pub fn disorderNetwork(self: *Harness) void {
        self.disorder = true;
    }
    pub fn losePackets(self: *Harness) void {
        self.loss = true;
    }
    pub fn isolate(self: *Harness, index: usize) !void {
        self.isolated = @intCast(index);
        for (0..1000) |_| self.tick();
    }
    pub fn heal(self: *Harness) void {
        self.isolated = null;
    }
    pub fn dropNextReply(self: *Harness) !void {
        self.drop_client_reply = true;
    }
    pub fn replyWasDropped(self: *Harness) bool {
        return !self.drop_client_reply;
    }
    pub fn dropReplyAndStopLeader(self: *Harness) void {
        self.drop_client_reply = true;
        self.crash_on_reply = true;
    }
    pub fn stoppedLeader(self: *Harness) usize {
        return self.crashed_leader.?;
    }
    pub fn primary(self: *Harness) usize {
        return self.nodes[0].replica.replica.primary_index(self.nodes[0].replica.replica.view);
    }
};

fn onRegistered(ctx: u128, _: *const vsr.RegisterResult) void {
    const self: *Harness = @ptrFromInt(@as(usize, @intCast(ctx)));
    self.registered = true;
}
fn onReply(ctx: u128, _: vsr.Operation, _: u64, data: []align(vsr.constants.cache_line_size) const u8) void {
    const self: *Harness = @ptrFromInt(@as(usize, @intCast(ctx)));
    if (data.len == 8) {
        self.reply = std.mem.readInt(u64, data[0..8], .little);
        self.replied = true;
    }
}

test "ordered commands survive primary failover and restart" {
    try @import("contract.zig").failover(Harness);
}
test "one replica cannot acknowledge or apply a new command" {
    try @import("contract.zig").minority(Harness);
}
test "two replicas commit and an offline replica catches up" {
    try @import("contract.zig").catchup(Harness);
}
test "duplicated and reordered messages preserve order" {
    try @import("contract.zig").disorder(Harness);
}
test "periodic packet loss preserves committed order" {
    try @import("contract.zig").loss(Harness);
}
test "lost client reply is retried without reapplying the command" {
    try @import("contract.zig").lostReply(Harness);
}
test "partitioned leader rejoins after a quorum elects a replacement" {
    try @import("contract.zig").partition(Harness);
}
test "application rejection reaches the submitter" {
    try @import("contract.zig").rejected(Harness);
}
test "lost reply followed by leader crash does not repeat the command" {
    try @import("contract.zig").retryFailover(Harness);
}
test "rolling independent restarts preserve committed state" {
    try @import("contract.zig").rollingRestart(Harness);
}
