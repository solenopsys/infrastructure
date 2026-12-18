const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const schema = @import("../entities/schema.zig");
const groups = @import("../entities/column_group.zig");
const tree = @import("../storage/tree.zig");
const partitions = @import("partitions.zig");
const query = @import("../query/scan.zig");
const parallel = @import("../query/parallel.zig");
const directory = @import("../storage/directory.zig");
const Error = @import("../errors.zig").Error;

const Hash = blocks.Hash;
const Store = blocks.Store;
const Value = schema.Value;
const State = partitions.State;
const Allocator = std.mem.Allocator;

pub const Table = struct {
    store: *Store,
    snapshot: Hash,
    state: State,

    pub const Options = struct {
        partition_width: u64,
        shards: u32 = 1,
        layout: Layout = .row,
    };

    pub const Input = struct {
        id: u64,
        values: []const Value,
    };
    pub const Change = struct { id: u64, values: ?[]const Value };

    pub const Layout = partitions.Layout;
    pub const Range = partitions.Range;
    pub const Route = directory.Route;
    pub const Predicate = query.Predicate;
    pub const Query = query.Query;
    pub const ScanStats = query.ScanStats;
    pub const Visitor = query.Visitor;
    pub const Summary = query.Summary;
    pub const ParallelSummary = parallel.Summary;

    pub fn create(store: *Store, options: Options, fields: []const schema.Field) Error!Table {
        if (options.partition_width == 0 or options.shards == 0) return error.InvalidPartitioning;
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const state: State = .{
            .layout = options.layout,
            .definition = try schema.save(storage, arena.allocator(), fields, null),
            .partition_width = options.partition_width,
            .shards = options.shards,
            .directory = null,
        };
        const snapshot = try state.save(storage);
        try storage.flush();
        return .{ .store = store, .snapshot = snapshot, .state = state };
    }

    pub fn open(store: *Store, snapshot: Hash) Error!Table {
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else store;
        return .{ .store = store, .snapshot = snapshot, .state = try State.load(storage, snapshot) };
    }

    /// Names and fields are owned by the caller's temporary arena.
    pub fn readFields(self: Table, temp: Allocator) Error![]const schema.Field {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        const fields = (try schema.load(storage, temp, self.state.definition)).fields;
        // Field names and variable defaults can borrow a session-owned block.
        for (fields) |*field| {
            field.name = try temp.dupe(u8, field.name);
            if (field.default) |value| field.default = try schema.copyValue(temp, value);
        }
        return fields;
    }

    pub fn layout(self: Table) Layout {
        return self.state.layout;
    }

    pub fn route(self: Table, id: u64) Route {
        return directory.route(self.state.shards, id / self.state.partition_width);
    }

    /// Upserts a batch of rows. The input may be unordered. IDs must be unique
    /// within the batch. Use the order of fields from the table definition.
    pub fn putBatch(self: *Table, rows: []const Input) Error!void {
        return self.changeBatch(Input, rows);
    }

    pub fn applyBatch(self: *Table, rows: []const Change) Error!void {
        return self.changeBatch(Change, rows);
    }

    fn changeBatch(self: *Table, comptime RowType: type, rows: []const RowType) Error!void {
        if (rows.len == 0) return;
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const definition = try schema.load(storage, temp, self.state.definition);
        const sorted = try temp.dupe(RowType, rows);
        std.mem.sortUnstable(RowType, sorted, {}, struct {
            fn lessThan(_: void, a: RowType, b: RowType) bool {
                return a.id < b.id;
            }
        }.lessThan);
        for (sorted, 0..) |row, index| {
            if (index != 0 and sorted[index - 1].id == row.id) return error.DuplicateKey;
            const values: ?[]const Value = row.values;
            if (values) |cells| try schema.validate(definition, cells);
        }

        var directory_writes: std.ArrayList(tree.Write) = .empty;
        var start: usize = 0;
        while (start < sorted.len) {
            const target = self.route(sorted[start].id);
            var end = start + 1;
            while (end < sorted.len and self.route(sorted[end].id).partition == target.partition) : (end += 1) {}
            const key = try temp.create([8]u8);
            key.* = directory.keyFor(target.partition);
            const root = if (try tree.get(storage, self.state.directory, key)) |ref| try directory.readHash(ref) else null;
            const next = switch (self.state.layout) {
                .row => try writeRows(RowType, storage, self.state, definition, target, root, sorted[start..end]),
                .column => try writeColumns(RowType, storage, self.state.definition, definition.fields, root, sorted[start..end]),
            };
            try directory_writes.append(temp, .{ .key = key, .value = if (next) |hash| try temp.dupe(u8, &hash) else null });
            start = end;
        }

        var updated = self.state;
        updated.directory = try tree.setBatch(storage, temp, updated.directory, directory_writes.items);
        const snapshot = try updated.save(storage);
        try storage.flush();
        self.state = updated;
        self.snapshot = snapshot;
    }

    pub fn alterSchema(self: *Table, fields: []const schema.Field) Error!void {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        var next = self.state;
        next.definition = try schema.alter(storage, arena.allocator(), next.definition, fields, next.directory != null);
        const snapshot = try next.save(storage);
        try storage.flush();
        self.state = next;
        self.snapshot = snapshot;
    }

    /// Reads a point with the caller's block cache and scratch arena.
    pub fn readRow(self: Table, storage: *Store, temp: Allocator, definition: schema.Layout, id: u64, selected: []const usize, out: []Value) Error!bool {
        var reader = PointReader.init(self, storage, definition);
        defer reader.deinit();
        if (!try reader.read(temp, id, selected, out)) return false;
        if (self.state.layout == .column) {
            for (out) |*value| value.* = try schema.copyValue(temp, value.*);
        }
        return true;
    }

    /// Keeps the current column group and its decoded projection across nearby
    /// index probes. A row borrows their bytes until the next read.
    pub const PointReader = struct {
        table: Table,
        store: *Store,
        definition: schema.Layout,
        scratch: std.heap.ArenaAllocator,
        hash: ?Hash = null,
        group: ?groups.Reader = null,

        pub fn init(table: Table, store: *Store, definition: schema.Layout) PointReader {
            return .{ .table = table, .store = store, .definition = definition, .scratch = .init(store.allocator) };
        }

        pub fn deinit(self: *PointReader) void {
            if (self.group) |group| group.close();
            self.scratch.deinit();
        }

        pub fn read(self: *PointReader, temp: Allocator, id: u64, selected: []const usize, out: []Value) Error!bool {
            std.debug.assert(selected.len == out.len);
            const state = self.table.state;
            const root_ref = (try tree.get(self.store, state.directory, &directory.keyFor(self.table.route(id).partition))) orelse return false;
            const root = try directory.readHash(root_ref);
            switch (state.layout) {
                .row => {
                    const ref = (try tree.get(self.store, root, &directory.keyFor(id))) orelse return false;
                    const row = try schema.openRow(self.store, temp, state.definition, self.definition, ref);
                    for (selected, out) |index, *value| value.* = try row.get(index, self.definition.fields[index]);
                },
                .column => {
                    const ref = (try tree.get(self.store, root, &directory.keyFor(id / groups.size))) orelse return false;
                    const hash = try directory.readHash(ref);
                    if (self.hash == null or !std.mem.eql(u8, &self.hash.?, &hash)) {
                        if (self.group) |group| group.close();
                        self.group = null;
                        self.hash = null;
                        _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
                        self.group = try groups.Reader.open(self.store, self.scratch.allocator(), hash, state.definition, self.definition.fields);
                        self.hash = hash;
                    }
                    const group = &self.group.?;
                    const slot: groups.Slot = @intCast(id % groups.size);
                    var positions = group.iterator(slot);
                    const position = positions.next() orelse return false;
                    if (position.slot != slot) return false;
                    for (selected, out) |index, *value| value.* = try group.get(index, position.index);
                },
            }
            return true;
        }
    };

    /// Scans intersecting partitions in primary key order. Callback values
    /// borrow the current page for the duration of the call.
    pub fn scan(self: Table, request: Query, context: ?*anyopaque, visitor: Visitor) Error!ScanStats {
        return query.scan(self.store, self.state, request, context, visitor);
    }

    pub fn summarize(self: Table, ids: Range, where: []const Predicate, field: ?u32) Error!Summary {
        return query.summarize(self.store, self.state, ids, where, field);
    }

    /// Executes the read against an immutable snapshot. Callers keep writes
    /// to this Store outside the query lifetime.
    pub fn summarizeParallel(
        self: Table,
        io: std.Io,
        max_workers: u32,
        ids: Range,
        where: []const Predicate,
        field: ?u32,
    ) Error!ParallelSummary {
        return parallel.summarize(self.store, self.state, io, max_workers, ids, where, field, .fixed);
    }

    /// Plan over independent block subtrees irrespective of the stored shard count.
    pub fn summarizeAdaptive(self: Table, io: std.Io, max_workers: u32, ids: Range, where: []const Predicate, field: ?u32) Error!ParallelSummary {
        return parallel.summarize(self.store, self.state, io, max_workers, ids, where, field, .levels);
    }

    pub fn summarizeWeighted(self: Table, io: std.Io, max_workers: u32, ids: Range, where: []const Predicate, field: ?u32) Error!ParallelSummary {
        return parallel.summarize(self.store, self.state, io, max_workers, ids, where, field, .weighted);
    }
};

// Job boundary for a local shard. A runtime can execute this job on its shard
// using the same root, row format, and ordered batch.
fn writeRows(
    comptime RowType: type,
    store: *Store,
    state: State,
    layout: schema.Layout,
    target: directory.Route,
    root: ?Hash,
    rows: []const RowType,
) Error!?Hash {
    if (target.shard != directory.route(state.shards, target.partition).shard) return error.BadFormat;
    var arena = std.heap.ArenaAllocator.init(store.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const keys = try temp.alloc([8]u8, rows.len);
    const writes = try temp.alloc(tree.Write, rows.len);
    for (rows, keys, writes) |row, *key, *write| {
        if (row.id / state.partition_width != target.partition) return error.BadFormat;
        key.* = directory.keyFor(row.id);
        const values: ?[]const Value = row.values;
        write.* = .{ .key = key, .value = if (values) |cells| try schema.storeRow(store, temp, state.definition, layout, cells) else null };
    }
    return tree.setBatch(store, temp, root, writes);
}

fn writeColumns(comptime RowType: type, store: *Store, definition: Hash, fields: []const schema.Field, root: ?Hash, rows: []const RowType) Error!?Hash {
    var arena = std.heap.ArenaAllocator.init(store.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    var changes: std.ArrayList(tree.Write) = .empty;
    var scratch = std.heap.ArenaAllocator.init(store.allocator);
    defer scratch.deinit();
    var start: usize = 0;
    while (start < rows.len) {
        const group_id = rows[start].id / groups.size;
        var end = start + 1;
        while (end < rows.len and rows[end].id / groups.size == group_id) : (end += 1) {}
        const key = try temp.create([8]u8);
        key.* = directory.keyFor(group_id);
        const previous = if (try tree.get(store, root, key)) |ref| try directory.readHash(ref) else null;
        var writes: [groups.size]groups.Write = undefined;
        for (rows[start..end], writes[0 .. end - start]) |row, *write| {
            write.* = .{ .slot = @intCast(row.id % groups.size), .values = row.values };
        }
        const updated = try groups.putBatch(store, scratch.allocator(), fields, definition, previous, writes[0 .. end - start]);
        _ = scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        try changes.append(temp, .{ .key = key, .value = if (updated) |hash| try temp.dupe(u8, &hash) else null });
        start = end;
    }
    return tree.setBatch(store, temp, root, changes.items);
}

test "empty adaptive scan preserves snapshot and validates selected field" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    const table = try Table.create(&store, .{ .partition_width = 5, .shards = 1 }, &.{.{ .id = 1, .name = "amount", .kind = .int }});
    try t.expectError(error.UnknownField, table.summarizeAdaptive(t.io, 4, .{}, &.{}, 42));
    const out = try table.summarizeAdaptive(t.io, 4, .{}, &.{}, 1);
    try t.expectEqual(0, out.workers);
    try t.expectEqual(0, out.summary.count);
    try t.expect(out.summary.sum == null);
}
