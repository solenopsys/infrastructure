const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const directory = @import("../storage/directory.zig");
const tree = @import("../storage/tree.zig");
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const Hash = blocks.Hash;
const Store = blocks.Store;

pub const Job = struct { target: directory.Route, root: Hash };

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
