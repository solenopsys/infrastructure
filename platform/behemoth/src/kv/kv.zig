const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const directory = @import("../storage/directory.zig");
const tree = @import("../storage/tree.zig");
const partitions = @import("partitions.zig");
const shards = @import("../query/shards.zig");
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const Hash = blocks.Hash;
const Store = blocks.Store;

pub const KV = struct {
    store: *Store,
    snapshot: Hash,
    state: partitions.State,
    partitioning: partitions.Partitioning,

    pub const Options = struct {
        split_keys: []const []const u8 = &.{},
        shards: u32 = 1,
    };

    pub const Input = struct { key: []const u8, value: []const u8 };
    pub const Change = struct { key: []const u8, value: ?[]const u8 };
    pub const Route = directory.Route;
    pub const Range = tree.Range;

    pub const Selection = union(enum) {
        all,
        range: Range,
        prefix: []const u8,
    };

    pub const Query = struct { keys: Selection = .all, offset: usize = 0, limit: ?usize = null };
    pub const Visitor = *const fn (?*anyopaque, Route, []const u8, []const u8) Error!bool;
    pub const Stats = struct { partitions: usize = 0, keys: usize = 0, workers: usize = 0 };
    pub const Batch = struct {
        values: []const ?[]const u8,
        arena: std.heap.ArenaAllocator,

        pub fn deinit(self: *Batch) void {
            self.arena.deinit();
            self.* = undefined;
        }
    };

    pub fn create(store: *Store, options: Options) Error!KV {
        if (options.shards == 0) return error.InvalidPartitioning;
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else store;
        const state: partitions.State = .{
            .partitioning = try partitions.Partitioning.save(storage, options.split_keys),
            .shards = options.shards,
            .root = null,
        };
        const snapshot = try state.save(storage);
        try storage.flush();
        return openState(store, snapshot, state);
    }

    pub fn open(store: *Store, snapshot: Hash) Error!KV {
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else store;
        return openState(store, snapshot, try partitions.State.load(storage, snapshot));
    }

    fn openState(store: *Store, snapshot: Hash, state: partitions.State) Error!KV {
        return .{
            .store = store,
            .state = state,
            .snapshot = snapshot,
            .partitioning = try partitions.Partitioning.load(store, state.partitioning),
        };
    }

    pub fn route(self: KV, key: []const u8) Route {
        return directory.route(self.state.shards, self.partitioning.partition(key));
    }

    pub fn put(self: *KV, key: []const u8, value: []const u8) Error!void {
        try self.putBatch(&.{.{ .key = key, .value = value }});
    }

    /// Compare against this snapshot. Null denotes absence, including for
    /// insert-if-absent. Concurrent writers must also commit a catalog transaction.
    pub fn compareExchange(self: *KV, key: []const u8, expected: ?[]const u8, replacement: ?[]const u8) Error!bool {
        const a = self.store.allocator;
        const current = try self.get(a, key);
        defer if (current) |bytes| a.free(bytes);
        if ((current == null) != (expected == null)) return false;
        if (current) |bytes| if (!std.mem.eql(u8, bytes, expected.?)) return false;
        if (replacement) |value| try self.put(key, value) else if (current != null) _ = try self.delete(key);
        return true;
    }

    /// Upserts an unordered batch. Each key may appear once in the batch.
    pub fn putBatch(self: *KV, entries: []const Input) Error!void {
        return self.changeBatch(Input, entries);
    }

    /// A null value deletes the key in the same batch as the other upserts.
    pub fn applyBatch(self: *KV, entries: []const Change) Error!void {
        return self.changeBatch(Change, entries);
    }

    fn changeBatch(self: *KV, comptime Operation: type, entries: []const Operation) Error!void {
        if (entries.len == 0) return;
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const sorted = try temp.dupe(Operation, entries);
        std.mem.sortUnstable(Operation, sorted, {}, struct {
            fn lessThan(_: void, left: Operation, right: Operation) bool {
                return std.mem.order(u8, left.key, right.key) == .lt;
            }
        }.lessThan);
        for (sorted[0 .. sorted.len - 1], sorted[1..]) |left, right| {
            if (std.mem.eql(u8, left.key, right.key)) return error.DuplicateKey;
        }

        var updates: std.ArrayList(tree.Write) = .empty;
        var start: usize = 0;
        while (start < sorted.len) {
            const target = self.route(sorted[start].key);
            var end = start + 1;
            while (end < sorted.len and self.partitioning.partition(sorted[end].key) == target.partition) : (end += 1) {}
            const key = try temp.create([8]u8);
            key.* = directory.keyFor(target.partition);
            const root = try self.partitionRoot(storage, key);
            const next = try writePartition(storage, root, sorted[start..end]);
            const value = if (next) |hash| try temp.dupe(u8, &hash) else null;
            try updates.append(temp, .{ .key = key, .value = value });
            start = end;
        }
        try self.publish(storage, try tree.setBatch(storage, temp, self.state.root, updates.items));
    }

    /// The value is owned by allocator. A missing key returns null.
    pub fn get(self: KV, allocator: Allocator, key: []const u8) Error!?[]u8 {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        return self.getWithStore(storage, allocator, key);
    }

    /// Preserves input order and duplicates while reusing the read cache.
    pub fn getMany(self: KV, allocator: Allocator, keys: []const []const u8) Error!Batch {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const values = try arena.allocator().alloc(?[]const u8, keys.len);
        for (keys, values) |key, *value| value.* = try self.getWithStore(storage, arena.allocator(), key);
        return .{ .values = values, .arena = arena };
    }

    /// Deletes a key range or prefix in one published snapshot.
    pub fn deleteRange(self: *KV, selection: Selection) Error!usize {
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const Collector = struct {
            temp: Allocator,
            entries: std.ArrayList(Change) = .empty,

            fn visit(context: ?*anyopaque, _: Route, key: []const u8, _: []const u8) Error!bool {
                const self_: *@This() = @ptrCast(@alignCast(context.?));
                try self_.entries.append(self_.temp, .{ .key = try self_.temp.dupe(u8, key), .value = null });
                return true;
            }
        };
        var collector: Collector = .{ .temp = arena.allocator() };
        _ = try self.scanInternal(.{ .keys = selection }, false, &collector, Collector.visit);
        try self.applyBatch(collector.entries.items);
        return collector.entries.items.len;
    }

    /// Reuses the supplied operation's read cache for multiple point lookups.
    /// storage must refer to the store that owns this snapshot.
    pub fn getWithStore(self: KV, storage: *Store, allocator: Allocator, key: []const u8) Error!?[]u8 {
        const root = try self.partitionRoot(storage, &directory.keyFor(self.route(key).partition));
        const ref = (try tree.get(storage, root, key)) orelse return null;
        const value = try storage.readRef(allocator, ref);
        return if (ref[0] == 1) @constCast(value) else try allocator.dupe(u8, value);
    }

    pub fn delete(self: *KV, key: []const u8) Error!bool {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        const partition_key = directory.keyFor(self.route(key).partition);
        const root = (try self.partitionRoot(storage, &partition_key)) orelse return false;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const next = try tree.set(storage, temp, root, key, null);
        if (next) |hash| {
            if (std.mem.eql(u8, &root, &hash)) return false;
        }
        const updated = try tree.set(storage, temp, self.state.root, &partition_key, if (next) |*hash| hash else null);
        try self.publish(storage, updated);
        return true;
    }

    fn partitionRoot(self: KV, storage: *Store, key: []const u8) Error!?Hash {
        const ref = (try tree.get(storage, self.state.root, key)) orelse return null;
        return try directory.readHash(ref);
    }

    fn publish(self: *KV, storage: *Store, root: ?Hash) Error!void {
        var updated = self.state;
        updated.root = root;
        const snapshot = try updated.save(storage);
        try storage.flush();
        self.state = updated;
        self.snapshot = snapshot;
    }

    /// The visitor receives byte-ordered keys. Key/value slices are borrowed
    /// for the duration of the callback, which can stop the scan.
    pub fn scan(self: KV, query: Query, context: ?*anyopaque, visitor: Visitor) Error!Stats {
        return self.scanInternal(query, true, context, visitor);
    }

    fn scanInternal(self: KV, query: Query, load_values: bool, context: ?*anyopaque, visitor: Visitor) Error!Stats {
        if (query.limit == 0) return .{};
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const keys = try select(arena.allocator(), query.keys);
        const bounds = Bounds.init(self.partitioning, keys) orelse return .{};
        var cursor: Cursor = .{
            .store = storage,
            .shard_count = self.state.shards,
            .keys = keys,
            .skip = query.offset,
            .load_values = load_values,
            .limit = query.limit,
            .context = context,
            .visitor = visitor,
        };
        _ = try tree.scan(storage, self.state.root, bounds.view(), &cursor, Cursor.visitPartition);
        return cursor.stats;
    }

    /// Counts matching keys on local shard workers. Writes to this Store stay
    /// outside the query lifetime.
    pub fn countParallel(self: KV, io: std.Io, max_workers: u32, selection: Selection) Error!Stats {
        return self.countKeys(io, max_workers, selection, false);
    }

    pub fn countAdaptive(self: KV, io: std.Io, max_workers: u32, selection: Selection) Error!Stats {
        return self.countKeys(io, max_workers, selection, true);
    }

    fn countKeys(self: KV, io: std.Io, max_workers: u32, selection: Selection, adaptive: bool) Error!Stats {
        if (max_workers == 0) return error.InvalidQuery;
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const keys = try select(temp, selection);
        const bounds = Bounds.init(self.partitioning, keys) orelse return .{};
        const initial = try shards.plan(storage, temp, self.state.root, self.state.shards, bounds.view());
        const jobs = if (adaptive) try shards.adapt(storage, temp, initial, max_workers, keys, false) else initial;
        const counts = try temp.alloc(usize, jobs.len);
        const work: Counter = .{ .keys = keys, .counts = counts };
        const workers = try shards.execute(self.store, temp, io, max_workers, jobs, work, Counter.run);
        var total: usize = 0;
        for (counts) |count| total += count;
        return .{ .partitions = initial.len, .keys = total, .workers = workers };
    }
};

fn select(temp: Allocator, selection: KV.Selection) Error!tree.Range {
    switch (selection) {
        .all => return .{},
        .range => |range| return range,
        .prefix => |prefix| {
            var length = prefix.len;
            while (length > 0 and prefix[length - 1] == 0xff) length -= 1;
            if (length == 0) return .{ .start = prefix };
            const upper = try temp.dupe(u8, prefix[0..length]);
            upper[length - 1] += 1;
            return .{ .start = prefix, .end = upper };
        },
    }
}

fn writePartition(store: *Store, root: ?Hash, entries: anytype) Error!?Hash {
    var arena = std.heap.ArenaAllocator.init(store.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const writes = try temp.alloc(tree.Write, entries.len);
    for (entries, writes) |entry, *write| {
        const value: ?[]const u8 = entry.value;
        write.* = .{ .key = entry.key, .value = if (value) |bytes| try store.putRef(temp, bytes, 1024) else null };
    }
    return tree.setBatch(store, temp, root, writes);
}

const Bounds = struct {
    start: ?[8]u8,
    end: ?[8]u8,
    reverse: bool,

    fn init(partitioning: partitions.Partitioning, keys: tree.Range) ?Bounds {
        if (keys.end) |end| {
            if (std.mem.order(u8, keys.start orelse "", end) != .lt) return null;
        }
        return .{
            .start = if (keys.start) |start| directory.keyFor(partitioning.partition(start)) else null,
            .end = if (keys.end) |end| directory.keyFor(partitioning.upperPartition(end)) else null,
            .reverse = keys.reverse,
        };
    }

    fn view(self: *const Bounds) tree.Range {
        return .{
            .start = if (self.start) |*key| key else null,
            .end = if (self.end) |*key| key else null,
            .reverse = self.reverse,
        };
    }
};

const Cursor = struct {
    store: *Store,
    shard_count: u32,
    keys: tree.Range,
    skip: usize,
    load_values: bool,
    limit: ?usize,
    context: ?*anyopaque,
    visitor: KV.Visitor,
    target: KV.Route = undefined,
    stats: KV.Stats = .{},

    fn visitPartition(context: ?*anyopaque, key: []const u8, value: []const u8) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(context.?));
        self.target = directory.route(self.shard_count, try directory.readKey(key));
        self.stats.partitions += 1;
        self.stats.workers = 1;
        return tree.scan(self.store, try directory.readHash(value), self.keys, self, visitEntry);
    }

    fn visitEntry(context: ?*anyopaque, key: []const u8, ref: []const u8) Error!bool {
        const self: *Cursor = @ptrCast(@alignCast(context.?));
        if (self.skip > 0) {
            self.skip -= 1;
            return true;
        }
        const value = if (self.load_values) try self.store.readRef(self.store.allocator, ref) else &.{};
        defer if (self.load_values and ref[0] == 1) self.store.allocator.free(value);
        self.stats.keys += 1;
        if (!try self.visitor(self.context, self.target, key, value)) return false;
        return self.limit != self.stats.keys;
    }
};

const Counter = struct {
    keys: tree.Range,
    counts: []usize,

    fn run(store: *Store, work: Counter, job: shards.Job, index: usize) Error!void {
        work.counts[index] = try tree.countRange(store, job.root, work.keys);
    }
};

test "compare exchange distinguishes empty, absent and binary values" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    var kv = try KV.create(&store, .{});
    try t.expect(try kv.compareExchange("k", null, ""));
    const before = kv.snapshot;
    try t.expect(!try kv.compareExchange("k", null, "wrong"));
    try t.expectEqual(before, kv.snapshot);
    try t.expect(try kv.compareExchange("k", "", "a\x00b"));
    try t.expect(!try kv.compareExchange("k", "a", null));
    try t.expect(try kv.compareExchange("k", "a\x00b", null));
    try t.expect(try kv.get(t.allocator, "k") == null);
}
