const std = @import("std");
const core = @import("vsr-core");
const allocator = std.testing.allocator;
const disk_size = 16 * 1024 * 64;

const Harness = struct {
    const Packet = struct { from: u8, to: u8, bytes: []u8 };
    const Guest = struct {
        owner: *Harness,
        id: u8,
        disk: []u8,
        node: core.Replica = undefined,
        messaging: core.Messaging = undefined,
        up: bool = false,
        applied: u64 = 0,
        count: usize = 0,
        values: [64]u8 = @splat(0),
        fn read(ctx: *anyopaque, off: u64, bytes: []u8) !void {
            const g: *Guest = @ptrCast(@alignCast(ctx));
            @memcpy(bytes, g.disk[@intCast(off)..][0..bytes.len]);
        }
        fn write(ctx: *anyopaque, off: u64, bytes: []const u8) !void {
            const g: *Guest = @ptrCast(@alignCast(ctx));
            @memcpy(g.disk[@intCast(off)..][0..bytes.len], bytes);
        }
        fn flush(_: *anyopaque) !void {}
        fn apply(ctx: *anyopaque, op: u64, bytes: []const u8) bool {
            const g: *Guest = @ptrCast(@alignCast(ctx));
            if (bytes.len != 1 or op <= g.applied or g.count == g.values.len) return false;
            g.applied = op;
            g.values[g.count] = bytes[0];
            g.count += 1;
            return true;
        }
        fn restore(_: *anyopaque, _: u64) void {}
        fn send(ctx: *anyopaque, to: u8, bytes: []const u8) void {
            const g: *Guest = @ptrCast(@alignCast(ctx));
            const copy = allocator.dupe(u8, bytes) catch @panic("allocation failed");
            g.owner.packets.append(allocator, .{ .from = g.id, .to = to, .bytes = copy }) catch @panic("allocation failed");
        }
    };
    nodes: [3]Guest = undefined,
    packets: std.ArrayList(Packet) = .empty,
    disorder: bool = false,
    loss: bool = false,
    packet_count: usize = 0,
    isolated: ?u8 = null,
    drop_client_reply: bool = false,
    crash_on_reply: bool = false,
    crashed_leader: ?usize = null,
    next_request_id: u128 = 1,
    pub fn init(self: *Harness) !void {
        self.* = .{};
        for (0..3) |i| {
            const disk = try allocator.alloc(u8, disk_size);
            @memset(disk, 0);
            self.nodes[i] = .{ .owner = self, .id = @intCast(i), .disk = disk };
            try self.start(i, true);
        }
        for (0..50) |_| try self.tick();
    }
    pub fn start(self: *Harness, i: usize, format: bool) !void {
        const g = &self.nodes[i];
        try g.node.open(allocator, .{
            .cluster = 7,
            .format = format,
            .membership = try core.Membership.init(3, @intCast(i)),
            .device = .{ .context = g, .read = Guest.read, .write = Guest.write, .flush = Guest.flush },
            .size = g.disk.len,
            .application = .{ .context = g, .apply = Guest.apply, .restore_through = Guest.restore },
            .transport = .{ .context = g, .send = Guest.send },
            .applied = g.applied,
            .election_timeout = @intCast(5 + i * 3),
        });
        g.messaging = .init(&g.node, .{ .context = g, .send = Guest.send });
        g.up = true;
    }
    pub fn stop(self: *Harness, i: usize) void {
        if (self.nodes[i].up) self.nodes[i].node.deinit();
        self.nodes[i].up = false;
    }
    pub fn deinit(self: *Harness) void {
        for (0..3) |i| {
            self.stop(i);
            allocator.free(self.nodes[i].disk);
        }
        for (self.packets.items) |p| allocator.free(p.bytes);
        self.packets.deinit(allocator);
    }
    fn tick(self: *Harness) !void {
        for (&self.nodes) |*n| if (n.up) {
            try n.node.tick();
            try n.messaging.tick();
        };
        var packets = self.packets;
        self.packets = .empty;
        var delivered: usize = 0;
        defer {
            for (delivered..packets.items.len) |offset| {
                const idx = if (self.disorder) packets.items.len - 1 - offset else offset;
                allocator.free(packets.items[idx].bytes);
            }
            packets.deinit(allocator);
        }
        for (0..packets.items.len) |offset| {
            const p = packets.items[if (self.disorder) packets.items.len - 1 - offset else offset];
            delivered = offset + 1;
            defer allocator.free(p.bytes);
            self.packet_count += 1;
            if (self.loss and self.packet_count % 3 == 0) continue;
            if (self.drop_client_reply and p.bytes.len >= 4 and std.mem.eql(u8, p.bytes[0..4], "VRP1")) {
                self.drop_client_reply = false;
                if (self.crash_on_reply) {
                    self.crash_on_reply = false;
                    self.crashed_leader = p.from;
                    self.stop(p.from);
                }
                continue;
            }
            if (self.isolated) |isolated| if (p.from == isolated or p.to == isolated) continue;
            for (0..if (self.disorder) @as(usize, 2) else 1) |_| {
                if (self.nodes[p.from].up and self.nodes[p.to].up) {
                    if (core.Messaging.isFrame(p.bytes)) {
                        try self.nodes[p.to].messaging.receive(p.from, p.bytes);
                    } else {
                        try self.nodes[p.to].node.receive(p.from, p.bytes);
                    }
                }
            }
        }
    }
    fn leader(self: *Harness) ?usize {
        var best: ?usize = null;
        for (&self.nodes, 0..) |*n, i| if (n.up and n.node.node.role == .leader) {
            if (best == null or self.nodes[best.?].node.node.term < n.node.node.term) best = i;
        };
        return best;
    }
    pub fn primary(self: *Harness) usize {
        return self.leader().?;
    }
    pub fn values(self: *Harness, i: usize) []const u8 {
        return self.nodes[i].values[0..self.nodes[i].count];
    }
    pub fn disorderNetwork(self: *Harness) void {
        self.disorder = true;
    }
    pub fn losePackets(self: *Harness) void {
        self.loss = true;
    }
    pub fn isolate(self: *Harness, index: usize) !void {
        self.isolated = @intCast(index);
        for (0..100) |_| try self.tick();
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
    pub fn submit(self: *Harness, value: u8) !u64 {
        return self.submitBytes(&.{value});
    }
    pub fn submitBytes(self: *Harness, bytes: []const u8) !u64 {
        const origin = for (0..3) |i| {
            if (self.nodes[i].up and (self.isolated == null or self.isolated.? != i) and (!self.crash_on_reply or self.leader() == null or self.leader().? != i)) break i;
        } else return error.NoReplica;
        const id = self.next_request_id;
        self.next_request_id += 1;
        try self.nodes[origin].messaging.submit(id, bytes);
        for (0..5000) |_| {
            try self.tick();
            if (self.nodes[origin].messaging.take()) |reply| return if (reply.accepted) reply.operation else 0;
        }
        return error.CommitTimeout;
    }
    pub fn waitApplied(self: *Harness, count: usize) !void {
        for (0..5000) |_| {
            try self.tick();
            var ready = true;
            for (&self.nodes) |*n| if (n.up and n.count < count) {
                ready = false;
            };
            if (ready) return;
        }
        return error.ApplyTimeout;
    }
};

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
