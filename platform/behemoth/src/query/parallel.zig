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
};

pub fn summarize(
    source: *Store,
    state: State,
    io: std.Io,
    max_workers: u32,
    ids: partitions.Range,
    where: []const query.Predicate,
    field: ?u32,
    adaptive: bool,
) Error!Summary {
    if (max_workers == 0) return error.InvalidQuery;
    var file = source.fileSession();
    defer if (file) |*session| session.deinit();
    const storage = if (file) |*session| session else source;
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
    const jobs = if (adaptive) try shards.adapt(storage, temp, initial, max_workers, if (column) group_bounds.partitions.view() else bounds.rows.view(), column) else initial;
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
    var result: Summary = .{ .workers = workers };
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
    try std.testing.expectError(error.InvalidQuery, summarize(&store, state, std.testing.io, 0, .{}, &.{}, null, true));
}
