//! Ptah jobs are deterministic. Only locally approved kernels may run.
const std = @import("std");
const rt = @import("rutineset");
const hs = rt.hash_set;
const Page = hs.Page;
const Hash = hs.Hash;
const monitor = @import("monitor.zig");
pub const Task = hs.Task;
const Store = @import("revolution-abi").storage.BlockStore;

// Versioned kernel descriptors are content-addressed Buddy pages.
fn xor(data: *Page, config: *const Page) void {
    for (data, config) |*b, key| b.* ^= key;
}
fn add(data: *Page, config: *const Page) void {
    for (data, config) |*b, term| b.* +%= term;
}
fn resolve(code: *const Page) !hs.Apply {
    if (!std.mem.allEqual(u8, code[4..], 0)) return error.UnknownCode;
    if (std.mem.eql(u8, code[0..4], "XOR1")) return xor;
    if (std.mem.eql(u8, code[0..4], "ADD1")) return add;
    return error.UnknownCode;
}

pub const Worker = struct {
    // This trusted pool is local to the Ptah executor. It is not the whole
    // node's physical memory. One cooperative Reactor services one job at a time.
    owners: ?rt.domains.Tree = null,
    executor: hs.Executor = undefined,
    graph: Page align(2) = undefined,
    pub fn run(self: *Worker, store: Store, task: Task) !Hash {
        const grant: rt.domains.Grant = .{
            .cpus = 1,
            .first_page = @intFromPtr(&self.executor) / 4096,
            .pages = @sizeOf(hs.Executor) / 4096,
        };
        if (self.owners == null) {
            var pool = grant;
            pool.rights = rt.domains.Grant.spawn;
            self.owners = try rt.domains.Tree.init(pool);
        }
        const tree = &self.owners.?;
        const child = try tree.create(rt.domains.root, grant);
        defer tree.destroy(rt.domains.root, child) catch unreachable;
        try hs.read(store, task.program, &self.graph);
        if (!std.mem.eql(u8, self.graph[0..4], "DAG1"))
            return self.executor.executeLoaded(store, &self.graph, task.input, resolve);
        const n: usize = self.graph[4];
        if (n == 0 or n > 16 or !std.mem.allEqual(u8, self.graph[5..8], 0) or
            !std.mem.allEqual(u8, self.graph[8 + n * @sizeOf(Step) ..], 0)) return error.InvalidGraph;
        const records: *const [16]Step = @ptrCast(self.graph[8..].ptr);
        var results: [16]Hash = undefined;
        var runner = Runner{ .store = store, .executor = &self.executor, .input = task.input };
        try executeDag(records[0..n], &runner, results[0..n]);
        return results[n - 1];
    }
};
const Runner = struct {
    store: Store,
    executor: *hs.Executor,
    input: Hash,
    fn publish(self: *Runner, page: *const Page) !Hash {
        const hash = hs.digest(page);
        try self.store.put(self.store.context, hash, page);
        return hash;
    }
    fn run(self: *Runner, task: Task) !Hash {
        var actual = task;
        if (std.mem.allEqual(u8, &actual.input, 0)) actual.input = self.input;
        return self.executor.execute(self.store, actual, resolve);
    }
};

/// A bounded DAG, in topological order. A step takes an explicit input or
/// the result of a predecessor. Fan-in uses an ordered page of result hashes.
pub const Step = extern struct { program: Hash, input: Hash, dependencies: u16 = 0 };
pub fn executeDag(steps: []const Step, runner: anytype, results: []Hash) !void {
    if (steps.len == 0 or steps.len > 16 or results.len != steps.len) return error.InvalidGraph;
    for (steps, 0..) |step, i| if (step.dependencies >> @intCast(i) != 0 or
        (step.dependencies != 0 and !std.mem.allEqual(u8, &step.input, 0))) return error.InvalidGraph;
    for (steps, 0..) |step, i| {
        var input = step.input;
        if (@popCount(step.dependencies) == 1) {
            input = results[@ctz(step.dependencies)];
        } else if (step.dependencies != 0) {
            var page: Page = @splat(0);
            page[0..4].* = "REF1".*;
            page[4] = @popCount(step.dependencies);
            var mask = step.dependencies;
            var offset: usize = 8;
            while (mask != 0) : (mask &= mask - 1) {
                page[offset..][0..32].* = results[@ctz(mask)];
                offset += 32;
            }
            input = try runner.publish(&page);
        }
        results[i] = try runner.run(Task{ .program = step.program, .input = input });
    }
}

pub fn choose(samples: anytype, now: u64, candidates: u8, local_blocks: u8) ?u8 {
    var best: ?u8 = null;
    var score: u64 = 0;
    for (samples.entries, 0..) |entry, i| {
        const bit = @as(u8, 1) << @intCast(i);
        if (candidates & bit == 0) continue;
        const sample = entry orelse continue;
        if (now -| sample.received_ns >= monitor.stale_ns) continue;
        const r = &sample.report;
        if (r.vcpus == 0) continue;
        var busy: u64 = 0;
        for (r.sets[0..r.set_count]) |set| busy +|= set.handler_ns;
        const load = @min(@as(u128, busy) * 1000 / @max(1, r.interval_ns), 1000);
        const rank = @as(u64, if (local_blocks & bit != 0) 1 else 0) * 1_000_000 + @as(u64, r.vcpus) * 1000 - @as(u64, @intCast(load));
        if (best == null or rank > score) {
            score = rank;
            best = @intCast(i);
        }
    }
    return best;
}

test "DAG passes predecessor hashes and publishes ordered fan-in, rejects cycles before execution" {
    const FakeRunner = struct {
        count: usize = 0,
        fn run(self: *@This(), task: Task) !Hash {
            self.count += 1;
            if (self.count == 2 or self.count == 3) try std.testing.expect(task.input[0] == 1);
            if (self.count == 4) try std.testing.expect(task.input[0] == 99);
            return task.program;
        }
        fn publish(_: *@This(), p: *const Page) !Hash {
            try std.testing.expect(p[4] == 2 and p[8] == 2 and p[40] == 3);
            return @splat(99);
        }
    };
    var r: FakeRunner = .{};
    var graph: [4]Step = undefined;
    for (&graph, [_]u16{ 0, 1, 1, 6 }, 1..) |*s, mask, i| s.* = .{ .program = @splat(@intCast(i)), .input = @splat(0), .dependencies = mask };
    var result: [4]Hash = undefined;
    try executeDag(&graph, &r, &result);
    try std.testing.expect(result[3][0] == 4);
    graph[0].dependencies = 2;
    try std.testing.expectError(error.InvalidGraph, executeDag(&graph, &r, &result));
    try std.testing.expect(r.count == 4);
}

test "placement respects freshness and data locality" {
    var table: monitor.Table(3) = .{};
    var sample = std.mem.zeroes(monitor.Report);
    sample.vcpus = 8;
    table.record(0, sample, 0);
    table.record(1, sample, monitor.stale_ns);
    sample.vcpus = 2;
    table.record(2, sample, monitor.stale_ns);
    try std.testing.expect(choose(&table, monitor.stale_ns, 7, 5) == 2);
    try std.testing.expect(choose(&table, monitor.stale_ns, 3, 5) == 1);
    try std.testing.expect(choose(&table, monitor.stale_ns, 1, 5) == null);
}

test "Ptah rejects malformed or corrupt programs and returns workspace on every exit" {
    const Memory = struct {
        pages: [4]Page = @splat(@splat(0)),
        corrupt: bool = false,
        writes: usize = 0,

        fn get(ctx: *anyopaque, hash: Hash, out: *Page) !void {
            const m: *@This() = @ptrCast(@alignCast(ctx));
            for (&m.pages) |*p| {
                if (!std.mem.eql(u8, &hs.digest(p), &hash)) continue;
                out.* = p.*;
                if (m.corrupt) out[0] ^= 1;
                return;
            }
            return error.NotFound;
        }
        fn put(ctx: *anyopaque, hash: Hash, data: *const Page) !void {
            const m: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqualSlices(u8, &hs.digest(data), &hash);
            m.writes += 1;
        }
    };
    var m: Memory = .{};
    const store: Store = .{ .context = &m, .get = Memory.get, .put = Memory.put };
    var worker: Worker = .{};
    const p = &m.pages[0];
    p[0..4].* = "RST1".*;
    p[4] = 9;
    m.pages[1][0..4].* = "XOR1".*;
    m.pages[2] = @splat(9);
    m.pages[3] = @splat(7);
    p[8..40].* = hs.digest(&m.pages[1]);
    p[40..72].* = hs.digest(&m.pages[2]);
    var task = Task{ .program = hs.digest(p), .input = hs.digest(&m.pages[3]) };
    try std.testing.expectError(error.InvalidManifest, worker.run(store, task));
    p[4] = 1;
    task.program = hs.digest(p);
    m.corrupt = true;
    try std.testing.expectError(error.CorruptBlock, worker.run(store, task));
    m.corrupt = false;
    m.pages[1][0] = 0;
    try std.testing.expectError(error.NotFound, worker.run(store, task));
    p[8..40].* = hs.digest(&m.pages[1]);
    task.program = hs.digest(p);
    try std.testing.expectError(error.UnknownCode, worker.run(store, task));
    try std.testing.expectEqual(0, m.writes);
    m.pages[1][0] = 'X';
    p[8..40].* = hs.digest(&m.pages[1]);
    task.program = hs.digest(p);
    const result = try worker.run(store, task);
    const expected: Page = @splat(14);
    try std.testing.expectEqualSlices(u8, &hs.digest(&expected), &result);
    try std.testing.expectEqual(1, m.writes);
    try std.testing.expectEqual(1, worker.owners.?.availableCpus(rt.domains.root));
}
