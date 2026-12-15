const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const directory = @import("../storage/directory.zig");
const tree = @import("../storage/tree.zig");
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const Hash = blocks.Hash;
const Store = blocks.Store;

pub const Job = struct { target: directory.Route, root: Hash, group: ?u64 = null };

pub fn plan(
    store: *Store,
    allocator: Allocator,
    root: ?Hash,
    shard_count: u32,
    range: tree.Range,
) Error![]const Job {
    const Planner = struct {
        allocator: Allocator,
        shard_count: u32,
        jobs: std.ArrayList(Job) = .empty,

        fn collect(context: ?*anyopaque, key: []const u8, value: []const u8) Error!bool {
            const self: *@This() = @ptrCast(@alignCast(context.?));
            try self.jobs.append(self.allocator, .{
                .target = directory.route(self.shard_count, try directory.readKey(key)),
                .root = try directory.readHash(value),
            });
            return true;
        }
    };
    var planner: Planner = .{ .allocator = allocator, .shard_count = shard_count };
    _ = try tree.scan(store, root, range, &planner, Planner.collect);
    return planner.jobs.items;
}

/// Expand complete tree levels until independent subtrees can occupy the
/// requested workers. Only the query owns this frontier. No snapshot changes.
pub fn adapt(store: *Store, temp: Allocator, initial: []const Job, workers: u32, range: tree.Range, column: bool) Error![]Job {
    if (workers == 0) return error.InvalidQuery;
    const Frontier = struct {
        jobs: std.ArrayList(Job) = .empty,
        temp: Allocator,
        parent: directory.Route = undefined,
        fn add(ptr: ?*anyopaque, root: Hash, group: ?u64) Error!void {
            const self: *@This() = @ptrCast(@alignCast(ptr.?));
            try self.jobs.append(self.temp, .{ .root = root, .target = self.parent, .group = group });
        }
    };
    var current = try temp.dupe(Job, initial);
    while (current.len > 0 and current.len < workers) {
        var next = Frontier{ .temp = temp };
        var changed = false;
        for (current) |job| {
            next.parent = job.target;
            if (job.group == null and try tree.splitPage(store, job.root, range, column, &next, Frontier.add)) {
                changed = true;
            } else try next.jobs.append(temp, job);
        }
        if (!changed) break;
        current = next.jobs.items;
    }
    // Adjacent ranges stay together, including ties in first/last-by queries.
    const count = @min(workers, current.len);
    for (current, 0..) |*job, i| job.target.shard = @intCast(@as(u128, i) * count / current.len);
    return current;
}

/// Dispatches jobs to local workers with one worker per active shard, bounded
/// by max_workers. The caller retains the immutable store snapshot and reads
/// each result after all workers have joined.
pub fn execute(
    source: *Store,
    temp: Allocator,
    io: std.Io,
    max_workers: u32,
    jobs: []const Job,
    context: anytype,
    comptime visit: fn (*Store, @TypeOf(context), Job, usize) Error!void,
) Error!usize {
    if (max_workers == 0) return error.InvalidQuery;
    if (jobs.len == 0) return 0;
    var by_shard: std.AutoHashMapUnmanaged(u32, usize) = .empty;
    const assignments = try temp.alloc(usize, jobs.len);
    for (jobs, assignments) |job, *assignment| {
        const entry = try by_shard.getOrPut(temp, job.target.shard);
        if (!entry.found_existing) entry.value_ptr.* = by_shard.count() - 1;
        assignment.* = entry.value_ptr.*;
    }
    const count = @min(max_workers, by_shard.count());

    var reader: SerializedBacking = undefined;
    const backing = if (source.backing) |backend| blk: {
        reader = .{ .io = io, .backend = backend };
        break :blk reader.interface();
    } else null;
    const Worker = struct {
        source: *Store,
        backing: ?blocks.Backing,
        jobs: []const Job,
        context: @TypeOf(context),
        indices: std.ArrayList(usize) = .empty,
        failure: ?Error = null,

        fn run(self: *@This()) void {
            const allocator = std.heap.smp_allocator;
            var store = if (self.backing) |backend|
                Store.initBacked(allocator, backend)
            else
                Store.borrowMemory(self.source, allocator);
            defer store.deinit();
            for (self.indices.items) |index| {
                visit(&store, self.context, self.jobs[index], index) catch |failure| {
                    self.failure = failure;
                    return;
                };
            }
        }
    };
    const workers = try temp.alloc(Worker, count);
    for (workers) |*worker| worker.* = .{ .source = source, .backing = backing, .jobs = jobs, .context = context };
    for (assignments, 0..) |assignment, index| try workers[assignment % count].indices.append(temp, index);

    const threads = try temp.alloc(std.Thread, count - 1);
    {
        var launched: usize = 0;
        defer for (threads[0..launched]) |thread| thread.join();
        for (threads, workers[0..threads.len]) |*thread, *worker| {
            thread.* = std.Thread.spawn(.{}, Worker.run, .{worker}) catch return error.WorkerStartFailed;
            launched += 1;
        }
        workers[count - 1].run();
    }
    for (workers) |worker| {
        if (worker.failure) |failure| return failure;
    }
    return count;
}

// A single Buddy can have one I/O ring. Workers process each block outside
// the lock while the backing itself handles a single read at a time.
const SerializedBacking = struct {
    io: std.Io,
    backend: blocks.Backing,
    mutex: std.Io.Mutex = .init,

    fn interface(self: *SerializedBacking) blocks.Backing {
        return .{ .context = self, .read = read, .write_many = readOnlyWrite, .flush = readOnlyFlush };
    }

    fn read(context: *anyopaque, allocator: Allocator, hash: Hash) Error!?[]u8 {
        const self: *SerializedBacking = @ptrCast(@alignCast(context));
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.backend.read(self.backend.context, allocator, hash);
    }

    fn readOnlyWrite(_: *anyopaque, _: []const []const u8, _: []const Hash) Error!void {
        return error.StorageFailure;
    }

    fn readOnlyFlush(_: *anyopaque) Error!void {
        return error.StorageFailure;
    }
};

test "adaptive planning handles empty work and does not rewrite input routes" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try t.expectError(error.InvalidQuery, adapt(&store, a, &.{}, 0, .{}, false));
    try t.expectEqual(0, (try adapt(&store, a, &.{}, 8, .{}, true)).len);
    const jobs = [_]Job{ .{ .target = .{ .partition = 1, .shard = 9 }, .root = @splat(1) }, .{ .target = .{ .partition = 2, .shard = 9 }, .root = @splat(2) } };
    const out = try adapt(&store, a, &jobs, 2, .{}, false);
    try t.expectEqual(9, jobs[1].target.shard);
    try t.expectEqual(1, out[1].target.shard);
    try t.expectEqual(jobs[1].root, out[1].root);
}

/// Minimize the heaviest contiguous range of indivisible jobs.
pub fn balance(jobs: []Job, weights: []const usize, workers: u32) Error!void {
    if (workers == 0 or jobs.len != weights.len) return error.InvalidQuery;
    if (jobs.len == 0) return;
    var lo: usize = 0;
    var hi: usize = 0;
    for (weights) |weight| {
        lo = @max(lo, weight);
        hi = std.math.add(usize, hi, weight) catch return error.InvalidQuery;
    }
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        var n: usize = 1;
        var sum: usize = 0;
        for (weights) |weight| {
            if (sum + weight > mid) {
                n += 1;
                sum = 0;
            }
            sum += weight;
        }
        if (n > workers) lo = mid + 1 else hi = mid;
    }
    var shard: u32 = 0;
    var sum: usize = 0;
    const n = @min(workers, jobs.len);
    for (jobs, weights, 0..) |*job, weight, i| {
        if (i != 0 and (sum + weight > lo or jobs.len - i == n - shard - 1)) {
            shard += 1;
            sum = 0;
        }
        job.target.shard = shard;
        sum += weight;
    }
}

test "weighted frontier keeps 101 blocks intact on seven workers" {
    var jobs: [101]Job = undefined;
    var weights: [101]usize = @splat(1);
    weights[0] = 100;
    for (&jobs, 0..) |*j, i| j.* = .{ .target = directory.route(1, i), .root = @splat(0) };
    try balance(&jobs, &weights, 7);
    try std.testing.expectEqual(1, jobs[1].target.shard);
    try std.testing.expectEqual(6, jobs[100].target.shard);
    try std.testing.expectError(error.InvalidQuery, balance(&jobs, &weights, 0));
}
