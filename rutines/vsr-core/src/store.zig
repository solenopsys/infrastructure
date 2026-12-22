//! Durable consensus state stored in a ring WAL with alternating checkpoints.
const std = @import("std");
const root = @import("root.zig");
const wal = @import("journal.zig");
const consensus = @import("consensus.zig");

pub const Store = struct {
    allocator: std.mem.Allocator,
    journal: wal.Journal,
    /// WAL record indices for logical log entries (base_index + 1 .. last_index).
    indices: std.ArrayList(u64) = .empty,
    /// Durable application results for logical entries (base_index + 1 .. last_index).
    results: std.ArrayList(?bool) = .empty,
    requests: std.AutoHashMap(u128, u64),
    term: u64 = 0,
    vote: ?u8 = null,
    commit: u64 = 0,
    base_index: u64 = 0,
    base_term: u64 = 0,
    applied_hint: u64 = 0,
    buffer: [wal.sector_size]u8 = undefined,
    write_buffer: [wal.payload_max]u8 = undefined,
    context: *anyopaque,
    apply_fn: *const fn (*anyopaque, u64, []const u8) anyerror!void,
    send_fn: *const fn (*anyopaque, u8, consensus.Message) void,
    snapshot_capture_fn: ?*const fn (*anyopaque) anyerror!?consensus.SnapshotData = null,
    snapshot_install_fn: ?*const fn (*anyopaque, u64, u64, []const u8) anyerror!bool = null,
    on_leader_fn: ?*const fn (*anyopaque) anyerror!void = null,

    pub fn open(
        allocator: std.mem.Allocator,
        device: root.Device,
        size: u64,
        cluster: u128,
        membership: root.Membership,
        format: bool,
        context: *anyopaque,
        apply_fn: *const fn (*anyopaque, u64, []const u8) anyerror!void,
        send_fn: *const fn (*anyopaque, u8, consensus.Message) void,
    ) !Store {
        var self: Store = .{
            .allocator = allocator,
            .journal = if (format) try wal.Journal.format(device, size) else try wal.Journal.open(device, size),
            .requests = std.AutoHashMap(u128, u64).init(allocator),
            .context = context,
            .apply_fn = apply_fn,
            .send_fn = send_fn,
        };
        errdefer self.deinit();

        if (!self.journal.isFormatted()) {
            if (!format) return error.UnformattedReplica;
            try self.journal.writeCheckpoint(.{
                .cluster = cluster,
                .member_count = membership.count,
                .member_index = membership.index,
                .vote = null,
                .term = 0,
                .commit = 0,
                .base_index = 0,
                .base_term = 0,
                .tail_record = 1,
            });
        } else if (format) {
            return error.ReplicaAlreadyFormatted;
        }

        const cp = self.journal.checkpoint;
        if (cp.cluster != cluster or cp.member_count != membership.count or cp.member_index != membership.index)
            return error.ReplicaIdentityMismatch;
        if (cp.base_index > cp.commit) return error.InvalidJournal;

        self.term = cp.term;
        self.vote = cp.vote;
        self.commit = cp.commit;
        self.base_index = cp.base_index;
        self.base_term = cp.base_term;

        var rec_idx: u64 = cp.tail_record;
        while (rec_idx <= self.journal.head) : (rec_idx += 1) {
            const record = try self.journal.read(rec_idx, &self.buffer);
            if (record.payload.len == 0) return error.InvalidJournal;
            switch (record.payload[0]) {
                2 => {
                    if (record.payload.len != 9) return error.InvalidJournal;
                    const from = std.mem.readInt(u64, record.payload[1..9], .little);
                    if (from == 0 or from <= self.base_index or from > self.base_index + self.indices.items.len)
                        return error.InvalidJournal;
                    var item = self.requests.iterator();
                    while (item.next()) |item_entry| {
                        if (item_entry.value_ptr.* >= from) item_entry.value_ptr.* = 0;
                    }
                    const keep: usize = @intCast(from - 1 - self.base_index);
                    self.indices.shrinkRetainingCapacity(keep);
                    self.results.shrinkRetainingCapacity(keep);
                },
                3 => {
                    try self.indices.append(allocator, rec_idx);
                    try self.results.append(allocator, null);
                    const logical = self.base_index + self.indices.items.len;
                    if (requestId(record.payload[1..])) |id| {
                        const prior = self.requests.get(id) orelse 0;
                        if (prior != 0) return error.InvalidJournal;
                        try self.requests.put(id, logical);
                    }
                },
                5 => {
                    if (record.payload.len != 10 or record.payload[9] > 1) return error.InvalidJournal;
                    const operation = std.mem.readInt(u64, record.payload[1..9], .little);
                    if (operation == 0 or operation > self.commit) return error.InvalidJournal;
                    if (operation <= self.base_index) continue;
                    const accepted = record.payload[9] == 1;
                    const slot = &self.results.items[@intCast(operation - 1 - self.base_index)];
                    if (slot.* != null and slot.*.? != accepted) return error.InvalidJournal;
                    slot.* = accepted;
                },
                else => return error.InvalidJournal,
            }
        }
        if (self.commit > self.base_index + self.indices.items.len) return error.InvalidJournal;
        return self;
    }

    pub fn deinit(self: *Store) void {
        self.indices.deinit(self.allocator);
        self.results.deinit(self.allocator);
        self.requests.deinit();
    }

    pub fn host(self: *Store) consensus.Host {
        return .{
            .context = self,
            .persist_vote = persistVote,
            .persist_commit = persistCommit,
            .base_index = baseIndex,
            .last_index = lastIndex,
            .term_at = termAt,
            .entry_at = entryAt,
            .truncate = truncate,
            .append = append,
            .apply = apply,
            .send = send,
            .snapshot_capture = snapshotCapture,
            .snapshot_install = snapshotInstall,
            .on_leader = onLeader,
        };
    }

    fn cast(context: *anyopaque) *Store {
        return @ptrCast(@alignCast(context));
    }

    fn persistVote(context: *anyopaque, term: u64, vote: ?u8) !void {
        const self = cast(context);
        if (term == 0 or term < self.term or (term == self.term and self.vote != null and self.vote != vote))
            return error.InvalidVote;
        if (term == self.term and self.vote == vote) return;
        var cp = self.journal.checkpoint;
        cp.term = term;
        cp.vote = vote;
        try self.journal.writeCheckpoint(cp);
        self.term = term;
        self.vote = vote;
    }

    fn baseIndex(context: *anyopaque) u64 {
        return cast(context).base_index;
    }

    fn lastIndex(context: *anyopaque) u64 {
        const self = cast(context);
        return self.base_index + self.indices.items.len;
    }

    fn persistCommit(context: *anyopaque, index: u64) !void {
        const self = cast(context);
        if (index < self.commit or index > self.base_index + self.indices.items.len) return error.InvalidCommit;
        if (index == self.commit) return;
        var cp = self.journal.checkpoint;
        cp.commit = index;
        try self.journal.writeCheckpoint(cp);
        self.commit = index;
    }

    fn get(self: *Store, index: u64) !wal.Record {
        if (index <= self.base_index or index > self.base_index + self.indices.items.len) return error.InvalidIndex;
        return self.journal.read(self.indices.items[@intCast(index - 1 - self.base_index)], &self.buffer);
    }

    /// Returned bytes borrow the store's scratch buffer and are valid only
    /// until its next read.
    pub fn entry(self: *Store, index: u64) !wal.Record {
        return self.get(index);
    }

    pub fn count(self: *const Store) u64 {
        return self.base_index + self.indices.items.len;
    }

    pub fn requestIndex(self: *const Store, id: u128) ?u64 {
        const index = self.requests.get(id) orelse return null;
        return if (index == 0 or index <= self.base_index) null else index;
    }

    fn termAt(context: *anyopaque, index: u64) !u64 {
        const self = cast(context);
        if (index == 0) return 0;
        if (index == self.base_index) return self.base_term;
        return (try self.get(index)).term;
    }

    fn entryAt(context: *anyopaque, index: u64) !consensus.Entry {
        const record = try cast(context).get(index);
        return .{ .term = record.term, .command = record.payload[1..] };
    }

    /// Advances the ring tail past `through`, freeing ring slots and bounded memory.
    /// `through` must be <= commit and <= applied.
    pub fn compact(self: *Store, through: u64) !void {
        if (through <= self.base_index) return;
        if (through > self.commit or through > self.base_index + self.indices.items.len) return error.InvalidIndex;
        const new_base_term = (try self.get(through)).term;
        const drop: usize = @intCast(through - self.base_index);
        const remaining = self.indices.items.len - drop;
        const new_tail: u64 = if (remaining > 0) self.indices.items[drop] else self.journal.head + 1;

        var cp = self.journal.checkpoint;
        cp.base_index = through;
        cp.base_term = new_base_term;
        cp.tail_record = new_tail;
        try self.journal.writeCheckpoint(cp);

        if (remaining > 0) {
            std.mem.copyForwards(u64, self.indices.items[0..remaining], self.indices.items[drop..]);
            std.mem.copyForwards(?bool, self.results.items[0..remaining], self.results.items[drop..]);
        }
        self.indices.shrinkRetainingCapacity(remaining);
        self.results.shrinkRetainingCapacity(remaining);
        self.base_index = through;
        self.base_term = new_base_term;

        // Prune compacted request IDs so the hash map stays bounded.
        var it = self.requests.iterator();
        while (it.next()) |kv| {
            if (kv.value_ptr.* <= through) kv.value_ptr.* = 0;
        }
    }

    /// Resets the log base to a newly installed snapshot from the leader.
    pub fn installSnapshotState(self: *Store, last_index: u64, last_term: u64) !void {
        if (last_index <= self.commit or last_term == 0) return error.InvalidIndex;
        const new_tail = self.journal.head + 1;
        var cp = self.journal.checkpoint;
        cp.base_index = last_index;
        cp.base_term = last_term;
        cp.commit = last_index;
        cp.tail_record = new_tail;
        try self.journal.writeCheckpoint(cp);

        self.indices.clearRetainingCapacity();
        self.results.clearRetainingCapacity();
        self.requests.clearRetainingCapacity();
        self.base_index = last_index;
        self.base_term = last_term;
        self.commit = last_index;
        self.applied_hint = last_index;
    }

    fn ensureRingRoom(self: *Store) !void {
        if (self.journal.liveCount() < self.journal.capacity) return;
        const compactable = @min(self.commit, self.applied_hint);
        if (compactable > self.base_index) {
            try self.compact(compactable);
        }
    }

    fn truncate(context: *anyopaque, from: u64) !void {
        const self = cast(context);
        if (from == 0 or from <= self.commit or from <= self.base_index or from > self.base_index + self.indices.items.len)
            return error.InvalidIndex;
        try self.ensureRingRoom();
        var data: [9]u8 = undefined;
        data[0] = 2;
        std.mem.writeInt(u64, data[1..9], from, .little);
        _ = try self.journal.append(self.term, &data);
        var item = self.requests.iterator();
        while (item.next()) |item_entry| {
            if (item_entry.value_ptr.* >= from) item_entry.value_ptr.* = 0;
        }
        const keep: usize = @intCast(from - 1 - self.base_index);
        self.indices.shrinkRetainingCapacity(keep);
        self.results.shrinkRetainingCapacity(keep);
    }

    fn append(context: *anyopaque, term: u64, command: []const u8) !void {
        const self = cast(context);
        if (command.len + 1 > wal.payload_max) return error.CommandTooLarge;
        try self.ensureRingRoom();
        try self.indices.ensureUnusedCapacity(self.allocator, 1);
        try self.results.ensureUnusedCapacity(self.allocator, 1);
        if (requestId(command)) |id| {
            if (self.requestIndex(id) != null) return error.DuplicateRequest;
            try self.requests.ensureUnusedCapacity(1);
        }
        const data = &self.write_buffer;
        data[0] = 3;
        @memcpy(data[1..][0..command.len], command);
        const position = try self.journal.append(term, data[0 .. command.len + 1]);
        self.indices.appendAssumeCapacity(position);
        self.results.appendAssumeCapacity(null);
        const logical = self.base_index + self.indices.items.len;
        if (requestId(command)) |id| self.requests.putAssumeCapacity(id, logical);
    }

    pub fn result(self: *const Store, index: u64) ?bool {
        if (index <= self.base_index or index > self.base_index + self.results.items.len) return null;
        return self.results.items[@intCast(index - 1 - self.base_index)];
    }

    pub fn recordResult(self: *Store, index: u64, accepted: bool) !void {
        if (index == 0 or index > self.commit) return error.InvalidResult;
        if (index <= self.base_index) return;
        if (self.result(index)) |previous| {
            if (previous != accepted) return error.InconsistentApplicationResult;
            return;
        }
        try self.ensureRingRoom();
        var data: [10]u8 = undefined;
        data[0] = 5;
        std.mem.writeInt(u64, data[1..9], index, .little);
        data[9] = @intFromBool(accepted);
        _ = try self.journal.append(self.term, &data);
        self.results.items[@intCast(index - 1 - self.base_index)] = accepted;
        if (index > self.applied_hint) self.applied_hint = index;
    }

    /// The application publishes its watermark atomically with accepted state.
    /// A crash may occur after publishing that watermark and before recording
    /// its result. Results for earlier operations must already be durable.
    pub fn recoverResults(self: *Store, applied: u64) !void {
        if (applied > self.commit) return error.InvalidApplicationWatermark;
        self.applied_hint = @max(self.applied_hint, applied);
        if (applied <= self.base_index) return;
        var index: u64 = self.base_index + 1;
        while (index < applied) : (index += 1) {
            if (self.result(index) == null) return error.MissingApplicationResult;
        }
        if (self.result(applied) == null) {
            self.recordResult(applied, true) catch |err| switch (err) {
                error.JournalFull => self.results.items[@intCast(applied - 1 - self.base_index)] = true,
                else => return err,
            };
        }
    }

    fn apply(context: *anyopaque, index: u64, command: []const u8) !void {
        const self = cast(context);
        try self.apply_fn(self.context, index, command);
        if (index > self.applied_hint) self.applied_hint = index;
    }

    fn send(context: *anyopaque, peer: u8, message: consensus.Message) void {
        const self = cast(context);
        self.send_fn(self.context, peer, message);
    }

    fn snapshotCapture(context: *anyopaque) !?consensus.SnapshotData {
        const self = cast(context);
        const f = self.snapshot_capture_fn orelse return null;
        return f(self.context);
    }

    fn snapshotInstall(context: *anyopaque, last_index: u64, last_term: u64, data: []const u8) !bool {
        const self = cast(context);
        const f = self.snapshot_install_fn orelse return false;
        if (!try f(self.context, last_index, last_term, data)) return false;
        try self.installSnapshotState(last_index, last_term);
        return true;
    }

    fn onLeader(context: *anyopaque) !void {
        const self = cast(context);
        if (self.on_leader_fn) |f| try f(self.context);
    }
};

fn requestId(command: []const u8) ?u128 {
    if (command.len < 17 or command[0] != 1) return null;
    return std.mem.readInt(u128, command[1..17], .little);
}

const Disk = struct {
    bytes: [wal.sector_size * 16]u8 = @splat(0),
    fn dev(self: *Disk) root.Device {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }
    fn read(ctx: *anyopaque, off: u64, data: []u8) !void {
        const self: *Disk = @ptrCast(@alignCast(ctx));
        @memcpy(data, self.bytes[@intCast(off)..][0..data.len]);
    }
    fn write(ctx: *anyopaque, off: u64, data: []const u8) !void {
        const self: *Disk = @ptrCast(@alignCast(ctx));
        @memcpy(self.bytes[@intCast(off)..][0..data.len], data);
    }
    fn flush(_: *anyopaque) !void {}
    fn apply(_: *anyopaque, _: u64, _: []const u8) !void {}
    fn send(_: *anyopaque, _: u8, _: consensus.Message) void {}
};

test "reopen recovers term, vote and a replaced log suffix" {
    var disk: Disk = .{};
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), true, &disk, Disk.apply, Disk.send);
    try Store.persistVote(&store, 1, 0);
    try Store.append(&store, 1, "a");
    try Store.append(&store, 1, "b");
    try Store.persistVote(&store, 2, 1);
    try Store.truncate(&store, 2);
    try Store.append(&store, 2, "c");
    store.deinit();
    store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), false, &disk, Disk.apply, Disk.send);
    defer store.deinit();
    try std.testing.expectEqual(2, store.term);
    try std.testing.expectEqual(@as(?u8, 1), store.vote);
    try std.testing.expectEqual(2, Store.lastIndex(&store));
    try std.testing.expectEqualStrings("c", (try Store.entryAt(&store, 2)).command);
}

test "disk cannot be opened as a different cluster member" {
    var disk: Disk = .{};
    try std.testing.expectError(error.UnformattedReplica, Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(3, 0), false, &disk, Disk.apply, Disk.send));
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(3, 0), true, &disk, Disk.apply, Disk.send);
    store.deinit();
    try std.testing.expectError(error.ReplicaAlreadyFormatted, Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(3, 0), true, &disk, Disk.apply, Disk.send));
    try std.testing.expectError(error.ReplicaIdentityMismatch, Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 43, try root.Membership.init(3, 0), false, &disk, Disk.apply, Disk.send));
    try std.testing.expectError(error.ReplicaIdentityMismatch, Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(3, 1), false, &disk, Disk.apply, Disk.send));
}

test "single node commits through durable store and restarts" {
    const State = struct {
        applied: u64 = 0,
        value: u8 = 0,
        fn apply(ctx: *anyopaque, index: u64, command: []const u8) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (index != self.applied + 1 or command.len != 1) return error.InvalidCommand;
            self.applied = index;
            self.value = command[0];
        }
    };
    var disk: Disk = .{};
    var state: State = .{};
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), true, &state, State.apply, Disk.send);
    var node = try consensus.Node.init(try root.Membership.init(1, 0), store.host(), store.term, store.vote, store.commit, state.applied, 2);
    try node.tick();
    try node.tick();
    try std.testing.expectEqual(1, try node.propose("x"));
    try std.testing.expectEqual(1, state.applied);
    store.deinit();
    store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), false, &state, State.apply, Disk.send);
    defer store.deinit();
    node = try consensus.Node.init(try root.Membership.init(1, 0), store.host(), store.term, store.vote, store.commit, state.applied, 2);
    try node.tick();
    try node.tick();
    try std.testing.expectEqual(2, try node.propose("y"));
    try std.testing.expectEqual(2, state.applied);
    try std.testing.expectEqual(@as(u8, 'y'), state.value);
}

test "committed command is replayed when application lags after restart" {
    const State = struct {
        applied: u64 = 0,
        fn apply(ctx: *anyopaque, index: u64, command: []const u8) !void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqualStrings("x", command);
            self.applied = index;
        }
    };
    var disk: Disk = .{};
    var state: State = .{};
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), true, &state, State.apply, Disk.send);
    try Store.persistVote(&store, 1, 0);
    try Store.append(&store, 1, "x");
    try Store.persistCommit(&store, 1);
    store.deinit();
    store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), false, &state, State.apply, Disk.send);
    defer store.deinit();
    var node = try consensus.Node.init(try root.Membership.init(1, 0), store.host(), store.term, store.vote, store.commit, state.applied, 2);
    try node.recover();
    try std.testing.expectEqual(1, state.applied);
}

test "application results survive reopen and conflicting results fail closed" {
    var disk: Disk = .{};
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), true, &disk, Disk.apply, Disk.send);
    try Store.persistVote(&store, 1, 0);
    try Store.append(&store, 1, "x");
    try Store.persistCommit(&store, 1);
    try store.recordResult(1, false);
    store.deinit();
    store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), false, &disk, Disk.apply, Disk.send);
    defer store.deinit();
    try std.testing.expectEqual(@as(?bool, false), store.result(1));
    try std.testing.expectError(error.InconsistentApplicationResult, store.recordResult(1, true));
}

test "recover receipt after application watermark was flushed first" {
    var disk: Disk = .{};
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), true, &disk, Disk.apply, Disk.send);
    try Store.persistVote(&store, 1, 0);
    try Store.append(&store, 1, "x");
    try Store.persistCommit(&store, 1);
    store.deinit();
    store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), false, &disk, Disk.apply, Disk.send);
    defer store.deinit();
    try store.recoverResults(1);
    try std.testing.expectEqual(@as(?bool, true), store.result(1));
}

test "store compacts ring and wraps past disk capacity across restarts" {
    var disk: Disk = .{};
    var store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), true, &disk, Disk.apply, Disk.send);
    try Store.persistVote(&store, 1, 0);
    // Write 40 commands into a 14-slot ring; auto-compaction must recycle slots cleanly.
    for (1..41) |i| {
        const byte: u8 = @intCast('a' + (i % 26));
        try Store.append(&store, 1, &.{byte});
        try Store.persistCommit(&store, i);
        try store.recordResult(i, true);
    }
    try std.testing.expectEqual(@as(u64, 40), store.count());
    try std.testing.expect(store.base_index > 0);
    store.deinit();

    store = try Store.open(std.testing.allocator, disk.dev(), disk.bytes.len, 42, try root.Membership.init(1, 0), false, &disk, Disk.apply, Disk.send);
    defer store.deinit();
    try std.testing.expectEqual(@as(u64, 40), store.count());
    try std.testing.expectEqual(@as(u64, 40), store.commit);
    try std.testing.expectEqual(@as(u64, 1), try Store.termAt(&store, store.base_index));
    try std.testing.expectEqualStrings(&.{@as(u8, @intCast('a' + (40 % 26)))}, (try Store.entryAt(&store, 40)).command);
}
