//! Replicated log state machine. Storage and message delivery are supplied by
//! the embedding host. No callback may reenter a Node while it is running.
const std = @import("std");
const Membership = @import("membership.zig").Membership;

pub const Entry = struct { term: u64, command: []const u8 };
pub const SnapshotData = struct { last_index: u64, last_term: u64, data: []const u8 };
pub const Message = union(enum) {
    vote: struct { term: u64, last_index: u64, last_term: u64 },
    vote_result: struct { term: u64, granted: bool },
    append: struct { term: u64, previous: u64, previous_term: u64, commit: u64, entry: ?Entry },
    append_result: struct { term: u64, success: bool, index: u64, previous: u64 },
    snapshot: struct { term: u64, last_index: u64, last_term: u64, data: []const u8 },
    snapshot_result: struct { term: u64, success: bool, index: u64 },
};

/// All mutating storage functions must durably flush before returning.
/// A failed storage operation stops the node; the host must reopen it.
pub const Host = struct {
    context: *anyopaque,
    persist_vote: *const fn (*anyopaque, u64, ?u8) anyerror!void,
    persist_commit: *const fn (*anyopaque, u64) anyerror!void,
    base_index: ?*const fn (*anyopaque) u64 = null,
    last_index: *const fn (*anyopaque) u64,
    term_at: *const fn (*anyopaque, u64) anyerror!u64,
    entry_at: *const fn (*anyopaque, u64) anyerror!Entry,
    truncate: *const fn (*anyopaque, u64) anyerror!void,
    append: *const fn (*anyopaque, u64, []const u8) anyerror!void,
    apply: *const fn (*anyopaque, u64, []const u8) anyerror!void,
    send: *const fn (*anyopaque, u8, Message) void,
    snapshot_capture: ?*const fn (*anyopaque) anyerror!?SnapshotData = null,
    snapshot_install: ?*const fn (*anyopaque, u64, u64, []const u8) anyerror!bool = null,
    on_leader: ?*const fn (*anyopaque) anyerror!void = null,
};

pub const Node = struct {
    membership: Membership,
    host: Host,
    term: u64,
    voted_for: ?u8,
    role: enum { follower, candidate, leader } = .follower,
    leader: ?u8 = null,
    votes: u8 = 0,
    commit: u64,
    applied: u64,
    next: [3]u64 = @splat(1),
    matched: [3]u64 = @splat(0),
    elapsed: u32 = 0,
    election_timeout: u32,
    failed: bool = false,

    pub fn init(membership: Membership, host: Host, term: u64, voted_for: ?u8, commit: u64, applied: u64, election_timeout: u32) !Node {
        if (election_timeout < 2 or (voted_for != null and voted_for.? >= membership.count) or applied > commit or commit > host.last_index(host.context)) return error.InvalidState;
        return .{ .membership = membership, .host = host, .term = term, .voted_for = voted_for, .commit = commit, .applied = applied, .election_timeout = election_timeout };
    }
    pub fn recover(self: *Node) !void {
        try self.applyCommitted();
    }

    fn base(self: *Node) u64 {
        return if (self.host.base_index) |f| f(self.host.context) else 0;
    }
    fn last(self: *Node) u64 {
        return self.host.last_index(self.host.context);
    }
    fn termAt(self: *Node, index: u64) !u64 {
        if (index == 0) return 0;
        return self.host.term_at(self.host.context, index);
    }
    fn persist(self: *Node, term: u64, vote: ?u8) !void {
        self.host.persist_vote(self.host.context, term, vote) catch |err| {
            self.failed = true;
            return err;
        };
        self.term = term;
        self.voted_for = vote;
    }
    fn follower(self: *Node, term: u64) !void {
        if (term > self.term) try self.persist(term, null);
        self.role = .follower;
        self.leader = null;
        self.votes = 0;
    }
    fn emit(self: *Node, peer: u8, message: Message) void {
        self.host.send(self.host.context, peer, message);
    }
    fn broadcastAppend(self: *Node) !void {
        for (0..self.membership.count) |i| {
            if (i != self.membership.index) try self.sendAppend(@intCast(i));
        }
    }
    fn sendAppend(self: *Node, peer: u8) !void {
        const b = self.base();
        if (self.next[peer] <= b) {
            if (self.host.snapshot_capture) |capture| {
                if (try capture(self.host.context)) |snap| {
                    self.emit(peer, .{ .snapshot = .{
                        .term = self.term,
                        .last_index = snap.last_index,
                        .last_term = snap.last_term,
                        .data = snap.data,
                    } });
                }
            }
            return;
        }
        const previous = self.next[peer] - 1;
        const previous_term = try self.termAt(previous);
        const entry: ?Entry = if (self.next[peer] <= self.last()) try self.host.entry_at(self.host.context, self.next[peer]) else null;
        self.emit(peer, .{ .append = .{ .term = self.term, .previous = previous, .previous_term = previous_term, .commit = self.commit, .entry = entry } });
    }
    fn becomeLeader(self: *Node) !void {
        self.role = .leader;
        self.leader = self.membership.index;
        self.next = @splat(self.last() + 1);
        self.matched = @splat(0);
        self.matched[self.membership.index] = self.last();
        self.elapsed = 0;
        if (self.host.on_leader) |cb| try cb(self.host.context);
        try self.broadcastAppend();
    }
    pub fn tick(self: *Node) !void {
        if (self.failed) return error.NodeFailed;
        self.elapsed +|= 1;
        if (self.role == .leader) {
            if (self.elapsed >= @max(1, self.election_timeout / 3)) {
                self.elapsed = 0;
                try self.broadcastAppend();
            }
        } else if (self.elapsed >= self.election_timeout) {
            if (self.term == std.math.maxInt(u64)) return error.TermOverflow;
            try self.persist(self.term + 1, self.membership.index);
            self.role = .candidate;
            self.leader = null;
            self.elapsed = 0;
            self.votes = @as(u8, 1) << @intCast(self.membership.index);
            if (self.membership.hasQuorum(self.votes)) return self.becomeLeader();
            const last_index = self.last();
            const last_term = try self.termAt(last_index);
            for (0..self.membership.count) |i| if (i != self.membership.index) {
                self.emit(@intCast(i), .{ .vote = .{ .term = self.term, .last_index = last_index, .last_term = last_term } });
            };
        }
    }
    pub fn propose(self: *Node, command: []const u8) !u64 {
        if (self.failed) return error.NodeFailed;
        if (self.role != .leader) return error.NotLeader;
        self.host.append(self.host.context, self.term, command) catch |err| {
            self.failed = true;
            return err;
        };
        const index = self.last();
        self.matched[self.membership.index] = index;
        try self.advanceCommit();
        try self.broadcastAppend();
        return index;
    }
    fn advanceCommit(self: *Node) !void {
        var index = self.last();
        while (index > self.commit) : (index -= 1) {
            if (try self.termAt(index) != self.term) continue;
            var votes: u8 = 0;
            for (0..self.membership.count) |i| if (self.matched[i] >= index) {
                votes |= @as(u8, 1) << @intCast(i);
            };
            if (self.membership.hasQuorum(votes)) {
                try self.setCommit(index);
                break;
            }
        }
        try self.applyCommitted();
    }
    fn setCommit(self: *Node, index: u64) !void {
        if (index <= self.commit) return;
        self.host.persist_commit(self.host.context, index) catch |err| {
            self.failed = true;
            return err;
        };
        self.commit = index;
    }
    fn applyCommitted(self: *Node) !void {
        while (self.applied < self.commit) {
            const index = self.applied + 1;
            const entry = try self.host.entry_at(self.host.context, index);
            self.host.apply(self.host.context, index, entry.command) catch |err| {
                self.failed = true;
                return err;
            };
            self.applied = index;
        }
    }
    pub fn receive(self: *Node, from: u8, message: Message) !void {
        if (self.failed) return error.NodeFailed;
        if (from >= self.membership.count or from == self.membership.index) return error.InvalidPeer;
        const incoming_term = switch (message) {
            inline else => |m| m.term,
        };
        if (incoming_term > self.term) try self.follower(incoming_term);
        switch (message) {
            .vote => |m| {
                const local_index = self.last();
                const local_term = try self.termAt(local_index);
                const current = m.last_term > local_term or (m.last_term == local_term and m.last_index >= local_index);
                const granted = m.term == self.term and current and (self.voted_for == null or self.voted_for.? == from);
                if (granted) {
                    try self.persist(self.term, from);
                    self.elapsed = 0;
                }
                self.emit(from, .{ .vote_result = .{ .term = self.term, .granted = granted } });
            },
            .vote_result => |m| {
                if (m.term != self.term or self.role != .candidate or !m.granted) return;
                self.votes |= @as(u8, 1) << @intCast(from);
                if (self.membership.hasQuorum(self.votes)) try self.becomeLeader();
            },
            .append => |m| {
                if (m.term < self.term) {
                    self.emit(from, .{ .append_result = .{ .term = self.term, .success = false, .index = self.last(), .previous = m.previous } });
                    return;
                }
                try self.follower(m.term);
                self.leader = from;
                self.elapsed = 0;
                const b = self.base();
                if (m.previous < b) {
                    if (m.entry == null or m.previous + 1 <= b) {
                        self.emit(from, .{ .append_result = .{ .term = self.term, .success = true, .index = b, .previous = m.previous } });
                        return;
                    }
                }
                if (m.previous > self.last() or try self.termAt(m.previous) != m.previous_term) {
                    self.emit(from, .{ .append_result = .{ .term = self.term, .success = false, .index = self.last(), .previous = m.previous } });
                    return;
                }
                var matched = m.previous;
                if (m.entry) |entry| {
                    if (entry.term == 0 or entry.term > m.term or m.previous == std.math.maxInt(u64)) return error.InvalidMessage;
                    const index = m.previous + 1;
                    if (index <= self.last() and try self.termAt(index) != entry.term) {
                        if (index <= self.commit) return error.CommittedConflict;
                        self.host.truncate(self.host.context, index) catch |err| {
                            self.failed = true;
                            return err;
                        };
                    }
                    if (index > self.last()) self.host.append(self.host.context, entry.term, entry.command) catch |err| {
                        self.failed = true;
                        return err;
                    };
                    matched = index;
                }
                try self.setCommit(@min(m.commit, matched));
                try self.applyCommitted();
                self.emit(from, .{ .append_result = .{ .term = self.term, .success = true, .index = matched, .previous = m.previous } });
            },
            .append_result => |m| {
                if (m.term != self.term or self.role != .leader) return;
                if (m.success) {
                    if (m.index > self.last()) return error.InvalidMessage;
                    self.matched[from] = @max(self.matched[from], m.index);
                    self.next[from] = self.matched[from] + 1;
                    try self.advanceCommit();
                    if (self.next[from] <= self.last()) try self.sendAppend(from);
                } else if (m.previous +| 1 == self.next[from] and self.next[from] > 1) {
                    self.next[from] -= 1;
                    try self.sendAppend(from);
                }
            },
            .snapshot => |m| {
                if (m.term < self.term) {
                    self.emit(from, .{ .snapshot_result = .{ .term = self.term, .success = false, .index = self.commit } });
                    return;
                }
                try self.follower(m.term);
                self.leader = from;
                self.elapsed = 0;
                if (m.last_index <= self.commit) {
                    self.emit(from, .{ .snapshot_result = .{ .term = self.term, .success = true, .index = self.commit } });
                    return;
                }
                const installed = if (self.host.snapshot_install) |install|
                    install(self.host.context, m.last_index, m.last_term, m.data) catch |err| {
                        self.failed = true;
                        return err;
                    }
                else
                    false;
                if (installed) {
                    self.commit = m.last_index;
                    self.applied = m.last_index;
                }
                self.emit(from, .{ .snapshot_result = .{ .term = self.term, .success = installed, .index = if (installed) m.last_index else self.commit } });
            },
            .snapshot_result => |m| {
                if (m.term != self.term or self.role != .leader) return;
                if (m.success) {
                    self.matched[from] = @max(self.matched[from], m.index);
                    self.next[from] = self.matched[from] + 1;
                    if (self.next[from] <= self.last()) try self.sendAppend(from);
                }
            },
        }
    }
};

const Simulation = struct {
    const Stored = struct { term: u64, bytes: [32]u8, len: usize };
    const Packet = struct { from: u8, to: u8, message: Message, bytes: [32]u8 = @splat(0), len: usize = 0 };
    const Disk = struct {
        sim: *Simulation,
        id: u8,
        term: u64 = 0,
        vote: ?u8 = null,
        entries: [16]Stored = undefined,
        count: u64 = 0,
        applied: u64 = 0,
        value: u8 = 0,
        fn host(self: *Disk) Host {
            return .{ .context = self, .persist_vote = persistVote, .persist_commit = persistCommit, .last_index = lastIndex, .term_at = termAt, .entry_at = entryAt, .truncate = truncate, .append = append, .apply = apply, .send = send };
        }
        fn cast(ctx: *anyopaque) *Disk {
            return @ptrCast(@alignCast(ctx));
        }
        fn persistVote(ctx: *anyopaque, term: u64, vote: ?u8) !void {
            const d = cast(ctx);
            d.term = term;
            d.vote = vote;
        }
        fn persistCommit(_: *anyopaque, _: u64) !void {}
        fn lastIndex(ctx: *anyopaque) u64 {
            return cast(ctx).count;
        }
        fn termAt(ctx: *anyopaque, index: u64) !u64 {
            return cast(ctx).entries[@intCast(index - 1)].term;
        }
        fn entryAt(ctx: *anyopaque, index: u64) !Entry {
            const e = &cast(ctx).entries[@intCast(index - 1)];
            return .{ .term = e.term, .command = e.bytes[0..e.len] };
        }
        fn truncate(ctx: *anyopaque, index: u64) !void {
            cast(ctx).count = index - 1;
        }
        fn append(ctx: *anyopaque, term: u64, bytes: []const u8) !void {
            const d = cast(ctx);
            if (d.count >= d.entries.len or bytes.len > 32) return error.Full;
            const e = &d.entries[@intCast(d.count)];
            e.* = .{ .term = term, .bytes = @splat(0), .len = bytes.len };
            @memcpy(e.bytes[0..bytes.len], bytes);
            d.count += 1;
        }
        fn apply(ctx: *anyopaque, index: u64, bytes: []const u8) !void {
            const d = cast(ctx);
            if (index != d.applied + 1 or bytes.len != 1) return error.OutOfOrder;
            d.applied = index;
            d.value = bytes[0];
        }
        fn send(ctx: *anyopaque, peer: u8, message: Message) void {
            const d = cast(ctx);
            var packet: Packet = .{ .from = d.id, .to = peer, .message = message };
            if (message == .append) if (message.append.entry) |entry| {
                packet.len = entry.command.len;
                @memcpy(packet.bytes[0..packet.len], entry.command);
            };
            d.sim.packets.append(std.testing.allocator, packet) catch @panic("out of memory");
        }
    };
    disks: [3]Disk = undefined,
    nodes: [3]Node = undefined,
    packets: std.ArrayList(Packet) = .empty,
    online: [3]bool = @splat(true),
    fn init(self: *Simulation) !void {
        self.* = .{};
        for (0..3) |i| {
            self.disks[i] = .{ .sim = self, .id = @intCast(i) };
            self.nodes[i] = try Node.init(try Membership.init(3, @intCast(i)), self.disks[i].host(), 0, null, 0, 0, @intCast(5 + i * 3));
        }
    }
    fn pump(self: *Simulation) !void {
        var processed: usize = 0;
        while (self.packets.items.len > 0) {
            processed += 1;
            if (processed > 1000) return error.MessageLoop;
            var packet = self.packets.orderedRemove(0);
            if (!self.online[packet.from] or !self.online[packet.to]) continue;
            if (packet.message == .append) {
                if (packet.message.append.entry) |*entry| entry.command = packet.bytes[0..packet.len];
            }
            try self.nodes[packet.to].receive(packet.from, packet.message);
        }
    }
    fn tick(self: *Simulation) !void {
        for (0..3) |i| if (self.online[i]) try self.nodes[i].tick();
        try self.pump();
    }
};

test "three replicas require a quorum and recover after leader loss" {
    var sim: Simulation = undefined;
    try sim.init();
    defer sim.packets.deinit(std.testing.allocator);
    for (0..6) |_| try sim.tick();
    try std.testing.expectEqual(.leader, sim.nodes[0].role);
    try std.testing.expectEqual(1, try sim.nodes[0].propose("a"));
    try sim.pump();
    try sim.tick();
    for (sim.disks) |disk| try std.testing.expectEqual(@as(u8, 'a'), disk.value);
    sim.online[0] = false;
    for (0..12) |_| try sim.tick();
    try std.testing.expectEqual(.leader, sim.nodes[1].role);
    try std.testing.expectEqual(2, try sim.nodes[1].propose("b"));
    try sim.pump();
    for (0..5) |_| try sim.tick();
    try std.testing.expectEqual(@as(u8, 'b'), sim.disks[2].value);
    sim.online[2] = false;
    try std.testing.expectEqual(3, try sim.nodes[1].propose("c"));
    try sim.pump();
    for (0..5) |_| try sim.tick();
    try std.testing.expectEqual(2, sim.nodes[1].commit);
    sim.online[0] = true;
    for (0..10) |_| try sim.tick();
    try std.testing.expectEqual(3, sim.nodes[1].commit);
    try std.testing.expectEqual(@as(u8, 'c'), sim.disks[0].value);
}
