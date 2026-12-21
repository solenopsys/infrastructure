//! Embedded replica. The owner drives ticks and forwards frames from peers.
const std = @import("std");
const root = @import("root.zig");
const consensus = @import("consensus.zig");
const wire = @import("wire.zig");
const Store = @import("store.zig").Store;
const wal = @import("journal.zig");
const raw_tag: u8 = 0;
const request_tag: u8 = 1;
const barrier_tag: u8 = 2;

pub const Replica = struct {
    store: Store,
    node: consensus.Node,
    application: root.Application,
    transport: root.Transport,
    snapshot: ?root.Snapshot = null,
    entry_buffer: [wal.payload_max - 1]u8 = undefined,
    send_buffer: [wire.frame_size_max]u8 = undefined,

    pub const Options = struct {
        cluster: u128,
        format: bool,
        membership: root.Membership,
        device: root.Device,
        size: u64,
        application: root.Application,
        transport: root.Transport,
        snapshot: ?root.Snapshot = null,
        /// The application must persist this watermark atomically with state.
        applied: u64,
        election_timeout: u32,
    };

    /// The replica must remain at the same address after open.
    pub fn open(self: *Replica, allocator: std.mem.Allocator, options: Options) !void {
        self.application = options.application;
        self.transport = options.transport;
        self.snapshot = options.snapshot;
        self.store = try Store.open(allocator, options.device, options.size, options.cluster, options.membership, options.format, self, apply, send);
        errdefer self.store.deinit();
        self.store.snapshot_capture_fn = captureSnapshot;
        self.store.snapshot_install_fn = installSnapshot;
        self.store.on_leader_fn = onLeader;
        try self.store.recoverResults(options.applied);
        self.node = try consensus.Node.init(options.membership, self.store.host(), self.store.term, self.store.vote, self.store.commit, @max(options.applied, self.store.base_index), options.election_timeout);
        try self.node.recover();
        // Internal barriers and rejected commands need not advance an
        // application watermark. Require only the last accepted application
        // command after synchronous replay has completed.
        var watermark = self.store.commit;
        while (watermark > self.store.base_index) : (watermark -= 1) {
            const accepted = self.store.result(watermark) orelse return error.MissingApplicationResult;
            if (!accepted) continue;
            const entry = try self.store.entry(watermark);
            if (entry.payload.len < 2) return error.InvalidJournal;
            if (entry.payload[1] != barrier_tag) break;
        }
        self.application.restore_through(self.application.context, watermark);
    }
    pub fn deinit(self: *Replica) void {
        self.store.deinit();
    }
    pub fn tick(self: *Replica) !void {
        try self.node.tick();
    }
    pub fn receive(self: *Replica, from: u8, frame: []const u8) !void {
        try self.node.receive(from, try wire.decode(frame));
    }
    /// Returns a log index, not an acknowledgement. A command becomes committed
    /// when `node.commit` reaches that index on the same leader term.
    pub fn propose(self: *Replica, command: []const u8) !u64 {
        if (command.len > wal.payload_max - 2) return error.CommandTooLarge;
        const entry = &self.entry_buffer;
        entry[0] = raw_tag;
        @memcpy(entry[1..][0..command.len], command);
        return self.node.propose(entry[0 .. command.len + 1]);
    }
    /// Identities must be unique to a logical request and remain stable across
    /// retries. Messaging owns forwarding and retry scheduling.
    pub fn proposeRequest(self: *Replica, id: u128, command: []const u8) !u64 {
        if (self.node.role != .leader) return error.NotLeader;
        if (id == 0) return error.InvalidRequestId;
        if (command.len > wal.payload_max - 18) return error.CommandTooLarge;
        if (try self.findRequest(id, command)) |found| {
            if (found > self.node.commit and (try self.store.entry(self.store.count())).term < self.node.term) {
                _ = try self.node.propose(&.{barrier_tag});
            }
            return found;
        }
        const entry = &self.entry_buffer;
        entry[0] = request_tag;
        std.mem.writeInt(u128, entry[1..17], id, .little);
        @memcpy(entry[17..][0..command.len], command);
        return self.node.propose(entry[0 .. command.len + 17]);
    }
    pub fn findRequest(self: *Replica, id: u128, command: []const u8) !?u64 {
        const index = self.store.requestIndex(id) orelse return null;
        const entry = try self.store.entry(index);
        if (entry.payload.len < 18 or entry.payload[1] != request_tag or std.mem.readInt(u128, entry.payload[2..18], .little) != id) return error.InvalidJournal;
        if (!std.mem.eql(u8, entry.payload[18..], command)) return error.RequestIdConflict;
        return index;
    }
    /// Advances the ring WAL tail past `through` (must be <= applied and commit).
    pub fn compact(self: *Replica, through: u64) !void {
        if (through > self.node.applied) return error.InvalidIndex;
        try self.store.compact(through);
    }
    /// Result durably recorded after the application callback.
    pub fn result(self: *const Replica, index: u64) ?bool {
        return self.store.result(index);
    }
    fn onLeader(context: *anyopaque) !void {
        const self: *Replica = @ptrCast(@alignCast(context));
        const last_index = self.store.count();
        if (last_index > self.node.commit) {
            const last_term = if (last_index == self.store.base_index)
                self.store.base_term
            else
                (try self.store.entry(last_index)).term;
            if (last_term < self.node.term) {
                _ = try self.node.propose(&.{barrier_tag});
            }
        }
    }
    fn captureSnapshot(context: *anyopaque) !?consensus.SnapshotData {
        const self: *Replica = @ptrCast(@alignCast(context));
        const snap = self.snapshot orelse return null;
        const op = self.node.applied;
        if (op == 0) return null;
        const term = if (op == self.store.base_index)
            self.store.base_term
        else
            (try self.store.entry(op)).term;
        const bytes = try snap.capture(snap.context, &self.entry_buffer);
        return .{ .last_index = op, .last_term = term, .data = bytes };
    }
    fn installSnapshot(context: *anyopaque, last_index: u64, _: u64, data: []const u8) !bool {
        const self: *Replica = @ptrCast(@alignCast(context));
        const snap = self.snapshot orelse return false;
        const ok = try snap.install(snap.context, last_index, data);
        if (ok) self.application.restore_through(self.application.context, last_index);
        return ok;
    }
    fn apply(context: *anyopaque, index: u64, command: []const u8) !void {
        const self: *Replica = @ptrCast(@alignCast(context));
        if (command.len == 0) return error.InvalidJournal;
        const accepted = switch (command[0]) {
            raw_tag => self.application.apply(self.application.context, index, command[1..]),
            request_tag => if (command.len >= 17) self.application.apply(self.application.context, index, command[17..]) else return error.InvalidJournal,
            barrier_tag => if (command.len == 1) true else return error.InvalidJournal,
            else => return error.InvalidJournal,
        };
        try self.store.recordResult(index, accepted);
    }
    fn send(context: *anyopaque, peer: u8, message: consensus.Message) void {
        const self: *Replica = @ptrCast(@alignCast(context));
        const frame = wire.encode(message, &self.send_buffer) catch return;
        self.transport.send(self.transport.context, peer, frame);
    }
};

const Cluster = struct {
    const sector = @import("journal.zig").sector_size;
    const Packet = struct { from: u8, to: u8, data: []u8 };
    const Guest = struct {
        cluster: *Cluster,
        id: u8,
        disk: [sector * 16]u8 = @splat(0),
        replica: Replica = undefined,
        applied: u64 = 0,
        value: u8 = 0,
        fn read(ctx: *anyopaque, off: u64, bytes: []u8) !void {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            @memcpy(bytes, self.disk[@intCast(off)..][0..bytes.len]);
        }
        fn write(ctx: *anyopaque, off: u64, bytes: []const u8) !void {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            @memcpy(self.disk[@intCast(off)..][0..bytes.len], bytes);
        }
        fn flush(_: *anyopaque) !void {}
        fn apply(ctx: *anyopaque, index: u64, command: []const u8) bool {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            std.debug.assert(index == self.applied + 1 and command.len == 1);
            self.applied = index;
            self.value = command[0];
            return true;
        }
        fn restore(ctx: *anyopaque, through: u64) void {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            std.debug.assert(self.applied == through);
        }
        fn send(ctx: *anyopaque, to: u8, frame: []const u8) void {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            const copy = std.testing.allocator.dupe(u8, frame) catch @panic("out of memory");
            self.cluster.packets.append(std.testing.allocator, .{ .from = self.id, .to = to, .data = copy }) catch @panic("out of memory");
        }
        fn capture(ctx: *anyopaque, out: []u8) ![]const u8 {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            out[0] = self.value;
            return out[0..1];
        }
        fn install(ctx: *anyopaque, op: u64, data: []const u8) !bool {
            const self: *Guest = @ptrCast(@alignCast(ctx));
            if (data.len != 1) return false;
            self.applied = op;
            self.value = data[0];
            return true;
        }
        fn start(self: *Guest, format: bool) !void {
            try self.replica.open(std.testing.allocator, .{
                .cluster = 42,
                .format = format,
                .membership = try root.Membership.init(3, self.id),
                .device = .{ .context = self, .read = read, .write = write, .flush = flush },
                .size = self.disk.len,
                .application = .{ .context = self, .apply = apply, .restore_through = restore },
                .transport = .{ .context = self, .send = send },
                .snapshot = .{ .context = self, .capture = capture, .install = install },
                .applied = self.applied,
                .election_timeout = 5 + @as(u32, self.id) * 3,
            });
        }
    };
    guests: [3]Guest = undefined,
    online: [3]bool = @splat(false),
    packets: std.ArrayList(Packet) = .empty,
    fn init(self: *Cluster) !void {
        self.* = .{};
        for (0..3) |i| {
            self.guests[i] = .{ .cluster = self, .id = @intCast(i) };
            try self.guests[i].start(true);
            self.online[i] = true;
        }
    }
    fn stop(self: *Cluster, i: usize) void {
        if (self.online[i]) self.guests[i].replica.deinit();
        self.online[i] = false;
    }
    fn start(self: *Cluster, i: usize) !void {
        try self.guests[i].start(false);
        self.online[i] = true;
    }
    fn deinit(self: *Cluster) void {
        for (0..3) |i| self.stop(i);
        for (self.packets.items) |p| std.testing.allocator.free(p.data);
        self.packets.deinit(std.testing.allocator);
    }
    fn pump(self: *Cluster) !void {
        var n: usize = 0;
        while (self.packets.items.len > 0) {
            n += 1;
            if (n > 1000) return error.MessageLoop;
            const packet = self.packets.orderedRemove(0);
            defer std.testing.allocator.free(packet.data);
            if (self.online[packet.from] and self.online[packet.to]) try self.guests[packet.to].replica.receive(packet.from, packet.data);
        }
    }
    fn tick(self: *Cluster) !void {
        for (0..3) |i| if (self.online[i]) try self.guests[i].replica.tick();
        try self.pump();
    }
};

test "three replicas persist quorum writes through failover and restart" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    try std.testing.expectEqual(.leader, cluster.guests[0].replica.node.role);
    _ = try cluster.guests[0].replica.propose("a");
    try cluster.pump();
    try cluster.tick();
    cluster.stop(0);
    for (0..12) |_| try cluster.tick();
    try std.testing.expectEqual(.leader, cluster.guests[1].replica.node.role);
    _ = try cluster.guests[1].replica.propose("b");
    try cluster.pump();
    try cluster.tick();
    try cluster.start(0);
    for (0..5) |_| try cluster.tick();
    for (&cluster.guests) |*guest| try std.testing.expectEqual(@as(u8, 'b'), guest.value);
    for (0..3) |i| cluster.stop(i);
    for (0..3) |i| try cluster.start(i);
    for (0..12) |_| try cluster.tick();
    for (&cluster.guests) |*guest| try std.testing.expectEqual(@as(u64, 2), guest.applied);
}

test "replica accepts a 12 KiB opaque command" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    var command: [12 * 1024]u8 = @splat(7);
    // Store the uncommitted entry on the leader only. The test application
    // accepts single-byte commands and must not apply this test payload.
    cluster.stop(1);
    cluster.stop(2);
    try std.testing.expectEqual(1, try cluster.guests[0].replica.propose(&command));
    try std.testing.expectEqual(0, cluster.guests[0].replica.node.commit);
    command[0] = 1;
}

test "restart does not fence application reads on an internal barrier" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    _ = try cluster.guests[0].replica.proposeRequest(17, "a");
    for (0..10) |_| try cluster.tick();
    const barrier = try cluster.guests[0].replica.node.propose(&.{barrier_tag});
    for (0..10) |_| try cluster.tick();
    try std.testing.expectEqual(barrier, cluster.guests[0].replica.node.commit);
    try std.testing.expectEqual(1, cluster.guests[0].applied);
    cluster.stop(0);
    try cluster.start(0);
    try std.testing.expectEqual(barrier, cluster.guests[0].replica.node.applied);
}

test "stale leader truncates conflicting uncommitted suffix after partition heals" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    try std.testing.expectEqual(.leader, cluster.guests[0].replica.node.role);
    _ = try cluster.guests[0].replica.proposeRequest(10, "a");
    for (0..10) |_| try cluster.tick();
    for (&cluster.guests) |*g| try std.testing.expectEqual(@as(u8, 'a'), g.value);

    // Isolate node 0 by stopping peers temporarily in delivery: propose an uncommitted
    // entry on node 0 while nodes 1 and 2 elect a new leader and commit a conflicting entry.
    cluster.online[1] = false;
    cluster.online[2] = false;
    const stale_op = try cluster.guests[0].replica.proposeRequest(99, "x");
    try std.testing.expectEqual(@as(u64, 2), stale_op);
    try std.testing.expectEqual(@as(u64, 1), cluster.guests[0].replica.node.commit);
    // Drop packets queued by stale leader.
    for (cluster.packets.items) |p| std.testing.allocator.free(p.data);
    cluster.packets.clearRetainingCapacity();

    // Bring nodes 1 and 2 online and isolate node 0.
    cluster.online[0] = false;
    cluster.online[1] = true;
    cluster.online[2] = true;
    for (0..20) |_| try cluster.tick();
    const new_leader: usize = if (cluster.guests[1].replica.node.role == .leader) 1 else 2;
    try std.testing.expectEqual(.leader, cluster.guests[new_leader].replica.node.role);
    _ = try cluster.guests[new_leader].replica.proposeRequest(11, "b");
    _ = try cluster.guests[new_leader].replica.proposeRequest(12, "c");
    for (0..20) |_| try cluster.tick();
    try std.testing.expectEqual(@as(u8, 'c'), cluster.guests[1].value);
    try std.testing.expectEqual(@as(u8, 'c'), cluster.guests[2].value);

    // Heal partition: node 0 must truncate uncommitted "x" and replicate "b" and "c".
    cluster.online[0] = true;
    for (0..30) |_| try cluster.tick();
    for (&cluster.guests) |*g| {
        try std.testing.expectEqual(@as(u64, 3), g.applied);
        try std.testing.expectEqual(@as(u8, 'c'), g.value);
    }
    // Truncated request ID 99 must no longer be present on node 0.
    try std.testing.expectEqual(@as(?u64, null), try cluster.guests[0].replica.findRequest(99, "x"));

    // Full restart preserves the converged log on all three replicas.
    for (0..3) |i| cluster.stop(i);
    for (0..3) |i| try cluster.start(i);
    for (0..15) |_| try cluster.tick();
    for (&cluster.guests) |*g| {
        try std.testing.expectEqual(@as(u64, 3), g.applied);
        try std.testing.expectEqual(@as(u8, 'c'), g.value);
    }
}

test "replica replays committed entries when application lags behind journal on restart" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    _ = try cluster.guests[0].replica.proposeRequest(1, "a");
    _ = try cluster.guests[0].replica.proposeRequest(2, "b");
    for (0..15) |_| try cluster.tick();
    try std.testing.expectEqual(@as(u64, 2), cluster.guests[0].applied);

    // Simulate application crash where journal committed op 2, but application only persisted op 1.
    cluster.stop(0);
    cluster.guests[0].applied = 1;
    cluster.guests[0].value = 'a';
    try cluster.start(0);
    try std.testing.expectEqual(@as(u64, 2), cluster.guests[0].applied);
    try std.testing.expectEqual(@as(u8, 'b'), cluster.guests[0].value);
}

test "uncommitted journal exhaustion fails closed without corrupting committed prefix" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    _ = try cluster.guests[0].replica.propose("a");
    for (0..10) |_| try cluster.tick();
    try std.testing.expectEqual(@as(u64, 1), cluster.guests[0].applied);

    // Stop followers so subsequent entries remain uncommitted and cannot be compacted.
    cluster.stop(1);
    cluster.stop(2);
    var hit_full = false;
    for (0..25) |i| {
        const res = cluster.guests[0].replica.propose(&.{@as(u8, 'b') + @as(u8, @intCast(i % 25))});
        if (res) |_| {} else |err| {
            try std.testing.expect(err == error.JournalFull or err == error.NodeFailed);
            hit_full = true;
            break;
        }
    }
    try std.testing.expect(hit_full);
    // Reopening node 0 recovers the durable committed prefix cleanly.
    cluster.stop(0);
    try cluster.start(0);
    try std.testing.expectEqual(@as(u64, 1), cluster.guests[0].applied);
    try std.testing.expectEqual(@as(u8, 'a'), cluster.guests[0].value);
}

test "ring compaction and snapshot install catch up a lagging follower" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    try std.testing.expectEqual(.leader, cluster.guests[0].replica.node.role);

    // Take follower 2 offline while quorum (0, 1) commits 20 commands (wrapping the 14-slot ring).
    cluster.stop(2);
    for (0..20) |i| {
        const ch: u8 = @intCast('a' + (i % 26));
        _ = try cluster.guests[0].replica.propose(&.{ch});
        for (0..6) |_| try cluster.tick();
    }
    try std.testing.expectEqual(@as(u64, 20), cluster.guests[0].applied);
    try std.testing.expectEqual(@as(u64, 20), cluster.guests[1].applied);
    try std.testing.expect(cluster.guests[0].replica.store.base_index > 0);
    const expected_val: u8 = @intCast('a' + (19 % 26));

    // Bring follower 2 back online: leader must install snapshot and bring it to op 20.
    try cluster.start(2);
    for (0..30) |_| try cluster.tick();
    try std.testing.expectEqual(@as(u64, 20), cluster.guests[2].applied);
    try std.testing.expectEqual(expected_val, cluster.guests[2].value);

    // One more write after snapshot install replicates normally to all 3 nodes.
    _ = try cluster.guests[0].replica.propose("Z");
    for (0..15) |_| try cluster.tick();
    for (&cluster.guests) |*g| {
        try std.testing.expectEqual(@as(u64, 21), g.applied);
        try std.testing.expectEqual(@as(u8, 'Z'), g.value);
    }

    // Full cold restart preserves converged state on all 3 nodes.
    for (0..3) |i| cluster.stop(i);
    for (0..3) |i| try cluster.start(i);
    for (0..15) |_| try cluster.tick();
    for (&cluster.guests) |*g| {
        try std.testing.expectEqual(@as(u64, 21), g.applied);
        try std.testing.expectEqual(@as(u8, 'Z'), g.value);
    }
}

test "new leader automatically commits prior-term uncommitted entries via barrier" {
    const cluster = try std.testing.allocator.create(Cluster);
    defer std.testing.allocator.destroy(cluster);
    try cluster.init();
    defer cluster.deinit();
    for (0..6) |_| try cluster.tick();
    try std.testing.expectEqual(.leader, cluster.guests[0].replica.node.role);

    // Propose "a" on leader 0, deliver the append to follower 1, then crash leader 0
    // before leader 0 receives append_result (so op 1 is replicated on 0 and 1, but commit == 0).
    _ = try cluster.guests[0].replica.propose("a");
    // Deliver only the append packet from 0 -> 1, drop the rest.
    var delivered_to_1 = false;
    var i: usize = 0;
    while (i < cluster.packets.items.len) : (i += 1) {
        const p = cluster.packets.items[i];
        if (p.from == 0 and p.to == 1 and !delivered_to_1) {
            try cluster.guests[1].replica.receive(0, p.data);
            delivered_to_1 = true;
        }
        std.testing.allocator.free(p.data);
    }
    cluster.packets.clearRetainingCapacity();
    try std.testing.expect(delivered_to_1);
    try std.testing.expectEqual(@as(u64, 0), cluster.guests[1].replica.node.commit);
    try std.testing.expectEqual(@as(u64, 1), cluster.guests[1].replica.store.count());

    // Stop leader 0; node 1 wins election and must automatically append a barrier and commit op 1.
    cluster.stop(0);
    for (0..25) |_| try cluster.tick();
    try std.testing.expectEqual(.leader, cluster.guests[1].replica.node.role);
    try std.testing.expectEqual(@as(u64, 1), cluster.guests[1].applied);
    try std.testing.expectEqual(@as(u8, 'a'), cluster.guests[1].value);
    try std.testing.expectEqual(@as(u64, 1), cluster.guests[2].applied);
    try std.testing.expectEqual(@as(u8, 'a'), cluster.guests[2].value);
}
