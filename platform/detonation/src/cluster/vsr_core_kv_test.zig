//! Exercises the new embedded core against Detonation's actual Behemoth state.
const std = @import("std");
const core = @import("vsr-core");
const kv = @import("replicated_kv.zig");
const allocator = std.testing.allocator;
const protocol_size = 1024 * 1024;
const kv_size = 2 * 1024 * 1024;

const Fixture = struct {
    bytes: []u8,
    arena: std.heap.ArenaAllocator = undefined,
    state: kv.State = undefined,
    replica: core.Replica = undefined,
    messaging: core.Messaging = undefined,
    up: bool = false,
    index: u8 = 0,
    count: u8 = 1,
    network: ?*Network = null,

    fn read(context: *anyopaque, offset: u64, buffer: []u8) !void {
        const self: *Fixture = @ptrCast(@alignCast(context));
        @memcpy(buffer, self.bytes[@intCast(offset)..][0..buffer.len]);
    }
    fn write(context: *anyopaque, offset: u64, buffer: []const u8) !void {
        const self: *Fixture = @ptrCast(@alignCast(context));
        @memcpy(self.bytes[@intCast(offset)..][0..buffer.len], buffer);
    }
    fn flush(_: *anyopaque) !void {}
    fn apply(context: *anyopaque, operation: u64, payload: []const u8) bool {
        const self: *Fixture = @ptrCast(@alignCast(context));
        const application = self.state.application();
        return application.apply.?(application.context, operation, payload);
    }
    fn restore(context: *anyopaque, operation: u64) void {
        const self: *Fixture = @ptrCast(@alignCast(context));
        const application = self.state.application();
        application.restore_through.?(application.recovery_context, operation);
    }
    fn send(context: *anyopaque, peer: u8, bytes: []const u8) void {
        const self: *Fixture = @ptrCast(@alignCast(context));
        const network = self.network orelse return;
        const copy = allocator.dupe(u8, bytes) catch @panic("out of memory");
        network.packets.append(allocator, .{ .from = self.index, .to = peer, .bytes = copy }) catch @panic("out of memory");
    }

    fn start(self: *Fixture, format: bool) !void {
        self.arena = .init(allocator);
        errdefer self.arena.deinit();
        const device = @import("revolution-abi").storage.SectorDevice{ .context = self, .read = read, .write = write, .flush = flush };
        try self.state.open(.{ .device = device, .base = protocol_size, .size = kv_size, .allocator = self.arena.allocator() });
        try self.replica.open(self.arena.allocator(), .{
            .cluster = 7,
            .format = format,
            .membership = try core.Membership.init(self.count, self.index),
            .device = .{ .context = self, .read = read, .write = write, .flush = flush },
            .size = protocol_size,
            .application = .{ .context = self, .apply = apply, .restore_through = restore },
            .transport = .{ .context = self, .send = send },
            .applied = self.state.operation(),
            .election_timeout = 5 + @as(u32, self.index) * 3,
        });
        self.messaging = .init(&self.replica, .{ .context = self, .send = send });
        self.up = true;
    }
    fn stop(self: *Fixture) void {
        if (!self.up) return;
        self.replica.deinit();
        self.arena.deinit();
        self.up = false;
    }
};

test "VSR core applies Detonation KV and preserves it on restart" {
    const fixture = try allocator.create(Fixture);
    defer allocator.destroy(fixture);
    fixture.* = .{ .bytes = try allocator.alloc(u8, protocol_size + kv_size) };
    defer allocator.free(fixture.bytes);
    @memset(fixture.bytes, 0);
    try fixture.start(true);
    defer fixture.stop();
    for (0..5) |_| try fixture.replica.tick();
    const op = try fixture.replica.propose(&.{ @backingInt(kv.Command.put), 1, 0, 'k', 'a' });
    try std.testing.expectEqual(@as(?bool, true), fixture.replica.result(op));
    try std.testing.expectEqual(op, fixture.state.operation());
    fixture.stop();
    try fixture.start(false);
    const value = (try fixture.state.get(allocator, "k")) orelse return error.MissingValue;
    defer allocator.free(value);
    try std.testing.expectEqualStrings("a", value);
    try std.testing.expectEqual(op, fixture.state.operation());
}

const Network = struct {
    const Packet = struct { from: u8, to: u8, bytes: []u8 };
    guests: [3]Fixture = undefined,
    packets: std.ArrayList(Packet) = .empty,
    drop_reply: bool = false,
    reply_dropped: bool = false,
    fn tick(self: *Network) !void {
        for (&self.guests) |*guest| if (guest.up) {
            try guest.replica.tick();
            try guest.messaging.tick();
        };
        var packets = self.packets;
        self.packets = .empty;
        defer packets.deinit(allocator);
        for (packets.items) |packet| {
            defer allocator.free(packet.bytes);
            if (self.drop_reply and packet.bytes.len >= 4 and std.mem.eql(u8, packet.bytes[0..4], "VRP1")) {
                self.drop_reply = false;
                self.reply_dropped = true;
                continue;
            }
            if (self.guests[packet.from].up and self.guests[packet.to].up) {
                if (core.Messaging.isFrame(packet.bytes)) {
                    try self.guests[packet.to].messaging.receive(packet.from, packet.bytes);
                } else {
                    try self.guests[packet.to].replica.receive(packet.from, packet.bytes);
                }
            }
        }
    }
    fn cleanup(self: *Network) void {
        for (&self.guests) |*guest| {
            guest.stop();
            allocator.free(guest.bytes);
        }
        for (self.packets.items) |packet| allocator.free(packet.bytes);
        self.packets.deinit(allocator);
    }
};

test "VSR core replicates Detonation KV across failover and restart" {
    const network = try allocator.create(Network);
    defer allocator.destroy(network);
    network.* = .{};
    for (0..3) |i| {
        network.guests[i] = .{ .bytes = try allocator.alloc(u8, protocol_size + kv_size), .index = @intCast(i), .count = 3, .network = network };
        @memset(network.guests[i].bytes, 0);
        try network.guests[i].start(true);
    }
    defer network.cleanup();
    for (0..100) |_| try network.tick();
    try std.testing.expectEqual(.leader, network.guests[0].replica.node.role);
    const first = try network.guests[0].replica.proposeRequest(101, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'a' });
    for (0..100) |_| try network.tick();
    for (&network.guests) |*guest| try std.testing.expectEqual(first, guest.state.operation());
    network.guests[0].stop();
    for (0..100) |_| try network.tick();
    try std.testing.expectEqual(.leader, network.guests[1].replica.node.role);
    try std.testing.expectEqual(first, try network.guests[1].replica.proposeRequest(101, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'a' }));
    try std.testing.expectError(error.RequestIdConflict, network.guests[1].replica.proposeRequest(101, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'x' }));
    const second = try network.guests[1].replica.proposeRequest(102, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'b' });
    try std.testing.expect(second > first);
    for (0..100) |_| try network.tick();
    network.guests[2].stop();
    const third = try network.guests[1].replica.proposeRequest(103, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'c' });
    for (0..100) |_| try network.tick();
    try std.testing.expectEqual(second, network.guests[1].replica.node.commit);
    try std.testing.expectEqual(second, network.guests[1].state.operation());
    try network.guests[2].start(false);
    for (0..100) |_| try network.tick();
    try std.testing.expectEqual(third, network.guests[1].state.operation());
    try network.guests[0].start(false);
    for (0..100) |_| try network.tick();
    for (&network.guests) |*guest| {
        try std.testing.expectEqual(third, guest.state.operation());
        const value = (try guest.state.get(allocator, "k")) orelse return error.MissingValue;
        defer allocator.free(value);
        try std.testing.expectEqualStrings("c", value);
    }
    for (&network.guests) |*guest| guest.stop();
    for (&network.guests) |*guest| try guest.start(false);
    for (0..100) |_| try network.tick();
    for (&network.guests) |*guest| {
        try std.testing.expectEqual(third, guest.state.operation());
        const value = (try guest.state.get(allocator, "k")) orelse return error.MissingValue;
        defer allocator.free(value);
        try std.testing.expectEqualStrings("c", value);
    }
}

test "Detonation KV request retries after a lost reply" {
    const network = try allocator.create(Network);
    defer allocator.destroy(network);
    network.* = .{};
    for (0..3) |i| {
        network.guests[i] = .{ .bytes = try allocator.alloc(u8, protocol_size + kv_size), .index = @intCast(i), .count = 3, .network = network };
        @memset(network.guests[i].bytes, 0);
        try network.guests[i].start(true);
    }
    defer network.cleanup();
    for (0..100) |_| try network.tick();
    network.drop_reply = true;
    try network.guests[2].messaging.submit(77, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'x' });
    var completion: ?core.Messaging.Completion = null;
    for (0..500) |_| {
        try network.tick();
        if (network.guests[2].messaging.take()) |result| {
            completion = result;
            break;
        }
    }
    try std.testing.expect(network.reply_dropped);
    try std.testing.expect(completion != null and completion.?.accepted);
    for (0..50) |_| try network.tick();
    for (&network.guests) |*guest| {
        try std.testing.expectEqual(completion.?.operation, guest.state.operation());
        const value = (try guest.state.get(allocator, "k")) orelse return error.MissingValue;
        defer allocator.free(value);
        try std.testing.expectEqualStrings("x", value);
    }
}

test "Detonation KV stale leader truncates conflicting uncommitted write" {
    const network = try allocator.create(Network);
    defer allocator.destroy(network);
    network.* = .{};
    for (0..3) |i| {
        network.guests[i] = .{ .bytes = try allocator.alloc(u8, protocol_size + kv_size), .index = @intCast(i), .count = 3, .network = network };
        @memset(network.guests[i].bytes, 0);
        try network.guests[i].start(true);
    }
    defer network.cleanup();
    for (0..100) |_| try network.tick();
    try std.testing.expectEqual(.leader, network.guests[0].replica.node.role);

    const first = try network.guests[0].replica.proposeRequest(201, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'a' });
    for (0..100) |_| try network.tick();
    for (&network.guests) |*guest| try std.testing.expectEqual(first, guest.state.operation());

    // Partition leader 0 and append an uncommitted conflicting write on it.
    network.guests[1].up = false;
    network.guests[2].up = false;
    _ = try network.guests[0].replica.proposeRequest(299, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'z' });
    for (network.packets.items) |p| allocator.free(p.bytes);
    network.packets.clearRetainingCapacity();

    // Majority (nodes 1 and 2) elects a new leader and commits k=b.
    network.guests[0].up = false;
    network.guests[1].up = true;
    network.guests[2].up = true;
    for (0..100) |_| try network.tick();
    const new_leader: usize = if (network.guests[1].replica.node.role == .leader) 1 else 2;
    try std.testing.expectEqual(.leader, network.guests[new_leader].replica.node.role);
    const second = try network.guests[new_leader].replica.proposeRequest(202, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'b' });
    for (0..100) |_| try network.tick();
    try std.testing.expectEqual(second, network.guests[1].state.operation());
    try std.testing.expectEqual(second, network.guests[2].state.operation());

    // Heal partition: node 0 must truncate uncommitted k=z and converge to k=b.
    network.guests[0].up = true;
    for (0..150) |_| try network.tick();
    for (&network.guests) |*guest| {
        try std.testing.expectEqual(second, guest.state.operation());
        const value = (try guest.state.get(allocator, "k")) orelse return error.MissingValue;
        defer allocator.free(value);
        try std.testing.expectEqualStrings("b", value);
    }

    // Full restart preserves k=b on all three nodes.
    for (&network.guests) |*guest| guest.stop();
    for (&network.guests) |*guest| try guest.start(false);
    for (0..100) |_| try network.tick();
    for (&network.guests) |*guest| {
        try std.testing.expectEqual(second, guest.state.operation());
        const value = (try guest.state.get(allocator, "k")) orelse return error.MissingValue;
        defer allocator.free(value);
        try std.testing.expectEqualStrings("b", value);
    }
}

test "Detonation KV replays committed journal entries when Behemoth lags on restart" {
    const fixture = try allocator.create(Fixture);
    defer allocator.destroy(fixture);
    fixture.* = .{ .bytes = try allocator.alloc(u8, protocol_size + kv_size) };
    defer allocator.free(fixture.bytes);
    @memset(fixture.bytes, 0);
    try fixture.start(true);
    defer fixture.stop();
    for (0..5) |_| try fixture.replica.tick();

    const op1 = try fixture.replica.proposeRequest(301, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'a' });
    try std.testing.expectEqual(op1, fixture.state.operation());

    // Snapshot Behemoth region at op1 before committing op2.
    const kv_snapshot = try allocator.dupe(u8, fixture.bytes[protocol_size..]);
    defer allocator.free(kv_snapshot);

    const op2 = try fixture.replica.proposeRequest(302, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'b' });
    try std.testing.expectEqual(op2, fixture.state.operation());

    // Roll back Behemoth region to op1 while keeping journal at op2, then restart.
    fixture.stop();
    @memcpy(fixture.bytes[protocol_size..], kv_snapshot);
    try fixture.start(false);
    try std.testing.expectEqual(op2, fixture.state.operation());
    const value = (try fixture.state.get(allocator, "k")) orelse return error.MissingValue;
    defer allocator.free(value);
    try std.testing.expectEqualStrings("b", value);
}
