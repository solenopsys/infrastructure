const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const schema = @import("../entities/schema.zig");
const tree = @import("../storage/tree.zig");
const partitions = @import("../table/partitions.zig");
const query = @import("scan.zig");
const shards = @import("shards.zig");
const Error = @import("../errors.zig").Error;

const Store = blocks.Store;
const State = partitions.State;

pub const Summary = struct {
    summary: query.Summary = .{},
    stats: query.ScanStats = .{},
    workers: usize = 0,
    jobs: usize = 0,
    planner_reads: usize = 0,
    peak_rows: usize = 0,
};

pub fn summarize(
    source: *Store,
    state: State,
    io: std.Io,
    max_workers: u32,
    ids: partitions.Range,
    where: []const query.Predicate,
    field: ?u32,
    strategy: enum { fixed, levels, weighted },
) Error!Summary {
    if (max_workers == 0) return error.InvalidQuery;
    var reads: usize = 0;
    var session = source.fileSession() orelse Store.borrowMemory(source, source.allocator);
    defer session.deinit();
    session.reads = &reads;
    const storage = &session;
    var arena = std.heap.ArenaAllocator.init(storage.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const layout = try schema.load(storage, temp, state.definition);
    var selected: [1]usize = undefined;
    const count: usize = if (field) |id| blk: {
        selected[0] = try query.numericIndex(layout, id);
        break :blk 1;
    } else 0;
    const filters = try query.Filter.bindAll(temp, layout, where);
    const bounds = partitions.Bounds.init(ids, state.partition_width) orelse return .{};
    const initial = try shards.plan(storage, temp, state.directory, state.shards, bounds.partitions.view());
    const column = state.layout == .column;
    const group_bounds = partitions.Bounds.init(ids, @import("../entities/column_group.zig").size) orelse return .{};
    const range = if (column) group_bounds.partitions.view() else bounds.rows.view();
    const jobs = if (strategy == .fixed) initial else blk: {
        const frontier = try shards.adapt(storage, temp, initial, if (strategy == .weighted) std.math.maxInt(u32) else max_workers, range, column);
        if (strategy == .weighted) {
            const weights = try temp.alloc(usize, frontier.len);
            var scratch = std.heap.ArenaAllocator.init(storage.allocator);
            defer scratch.deinit();
            for (frontier, weights) |job, *weight| {
                if (job.group != null) {
                    _ = scratch.reset(.retain_capacity);
                    const reader = try @import("../entities/column_group.zig").Reader.open(storage, scratch.allocator(), job.root, state.definition, layout.fields);
                    defer reader.close();
                    weight.* = reader.row_count;
                } else weight.* = try tree.leafWeight(storage, job.root);
            }
            try shards.balance(frontier, weights, max_workers);
        }
        break :blk frontier;
    };
    const results = try temp.alloc(Partial, jobs.len);
    const context: Work = .{
        .state = state,
        .layout = layout,
        .filters = filters,
        .selected = selected[0..count],
        .row_range = bounds.rows.view(),
        .results = results,
    };
    const workers = try shards.execute(source, temp, io, max_workers, jobs, context, Work.visit);
    var result: Summary = .{ .workers = workers, .planner_reads = reads, .jobs = jobs.len };
    var loads: std.AutoHashMapUnmanaged(u32, usize) = .empty;
    for (jobs, results) |job, partial| {
        const entry = try loads.getOrPut(temp, job.target.shard);
        if (!entry.found_existing) entry.value_ptr.* = 0;
        entry.value_ptr.* += partial.stats.rows_examined;
        result.peak_rows = @max(result.peak_rows, entry.value_ptr.*);
    }
    for (results) |partial| {
        result.summary.merge(partial.summary);
        result.stats.groups_pruned += partial.stats.groups_pruned;
        result.stats.rows_examined += partial.stats.rows_examined;
        result.stats.rows_returned += partial.stats.rows_returned;
    }
    result.stats.partitions = initial.len;
    return result;
}

const Partial = struct { summary: query.Summary = .{}, stats: query.ScanStats = .{} };

const Work = struct {
    state: State,
    layout: schema.Layout,
    filters: []const query.Filter,
    selected: []const usize,
    row_range: tree.Range,
    results: []Partial,

    fn visit(store: *Store, work: Work, job: shards.Job, index: usize) Error!void {
        var scratch = std.heap.ArenaAllocator.init(store.allocator);
        defer scratch.deinit();
        var projected: [1]schema.Value = undefined;
        var result: Partial = .{};
        var cursor: query.Cursor = .{
            .state = work.state,
            .store = store,
            .layout = work.layout,
            .filters = work.filters,
            .selected = work.selected,
            .projected = projected[0..work.selected.len],
            .scratch = &scratch,
            .row_range = work.row_range,
            .limit = null,
            .context = &result.summary,
            .visitor = query.Summary.visit,
        };
        if (job.group) |g| try cursor.runGroup(job.target, g, job.root) else _ = try cursor.runPartition(job.target, job.root);
        result.stats = cursor.stats;
        work.results[index] = result;
    }
};

test "parallel work rejects zero worker budget before loading any blocks" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const state = State{ .layout = .column, .definition = @splat(0), .directory = null, .partition_width = 1, .shards = 1 };
    try std.testing.expectError(error.InvalidQuery, summarize(&store, state, std.testing.io, 0, .{}, &.{}, null, .levels));
}
