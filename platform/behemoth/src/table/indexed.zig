const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const schema = @import("../entities/schema.zig");
const Table = @import("table.zig").Table;
const Row = @import("../entities/entity.zig").Row;
const KV = @import("../kv/kv.zig").KV;
const indexing = @import("index.zig");
const query = @import("../query/records.zig");
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;
const Store = blocks.Store;
const Hash = blocks.Hash;
const Value = schema.Value;

pub const State = struct {
    rows: Table,
    next_id: u64,
    indexes: []indexing.Index,

    fn save(self: State, storage: *Store, temp: Allocator) Error!Hash {
        var bytes: format.Bytes = .empty;
        try bytes.appendSlice(temp, &self.rows.snapshot);
        try format.append(u64, &bytes, temp, self.next_id);
        try format.append(u32, &bytes, temp, try format.length(self.indexes.len));
        for (self.indexes) |idx| try idx.write(temp, &bytes);
        const snapshot = try storage.putObject(.indexed_table_snapshot, bytes.items);
        try storage.flush();
        return snapshot;
    }

    pub fn primary(self: State) ?indexing.Index {
        if (self.indexes.len != 0 and self.indexes[0].definition.name.len == 0) return self.indexes[0];
        return null;
    }
};

pub const IndexedTable = struct {
    store: *Store,
    snapshot: Hash,

    pub const Direction = indexing.Direction;
    pub const Collation = indexing.Collation;
    pub const IndexColumn = indexing.Column;
    pub const IndexDefinition = indexing.Definition;
    pub const IndexConfig = indexing.Config;
    pub const Query = query.Query;
    pub const Filter = query.Filter;
    pub const Predicate = query.Predicate;
    pub const ScanStats = query.Stats;
    pub const Visitor = Table.Visitor;
    pub const freeValues = query.freeValues;
    pub const Options = struct {
        table: Table.Options,
        primary_key: []const IndexColumn = &.{},
        primary_partitions: KV.Options = .{},
        indexes: []const IndexConfig = &.{},
    };
    pub const Conflict = enum { update, ignore, fail };
    pub const MergeRule = @import("merge.zig").Rule;
    pub const Input = struct {
        /// Omitted fields retain their previous values on conflict.
        rules: []const MergeRule = &.{},
        values: []const Value,
        on_conflict: Conflict = .update,
        conflict_index: ?[]const u8 = null,
        merge: ?Merge = null,
    };
    pub const Merge = struct {
        context: ?*anyopaque = null,
        apply: *const fn (?*anyopaque, []const Value, []const Value, []Value) Error!void,
    };
    pub const RowKey = union(enum) { primary: []const Value, internal: u64 };
    pub const Change = union(enum) {
        put: Input,
        delete: RowKey,
        patch: struct { key: RowKey, cells: []const Cell },
    };
    pub const Cell = struct { field: u32, value: Value };

    pub fn create(store: *Store, options: Options, fields: []const schema.Field) Error!IndexedTable {
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else store;
        var arena = std.heap.ArenaAllocator.init(store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const rows = try Table.create(store, options.table, fields);
        const layout = try schema.load(storage, temp, rows.state.definition);
        const has_primary = options.primary_key.len != 0;
        const indexes = try temp.alloc(indexing.Index, options.indexes.len + @intFromBool(has_primary));
        if (has_primary) {
            indexes[0] = try createIndex(store, layout, .{
                .definition = .{ .name = "", .columns = options.primary_key, .unique = true },
                .partitions = options.primary_partitions,
            }, true);
        }
        var names: std.StringHashMapUnmanaged(void) = .empty;
        for (options.indexes, indexes[@intFromBool(has_primary)..]) |config, *idx| {
            if ((try names.getOrPut(temp, config.definition.name)).found_existing) return error.InvalidSchema;
            idx.* = try createIndex(store, layout, config, false);
        }
        const state: State = .{ .rows = rows, .next_id = 1, .indexes = indexes };
        return .{ .store = store, .snapshot = try state.save(storage, temp) };
    }

    pub fn open(store: *Store, snapshot: Hash) Error!IndexedTable {
        const self: IndexedTable = .{ .store = store, .snapshot = snapshot };
        var arena = std.heap.ArenaAllocator.init(store.allocator);
        defer arena.deinit();
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        _ = try self.load(if (file) |*session| session else store, arena.allocator());
        return self;
    }

    pub fn load(self: IndexedTable, storage: *Store, temp: Allocator) Error!State {
        var parser: format.Reader = .{ .remaining = try storage.readObject(temp, .indexed_table_snapshot, self.snapshot) };
        const row_hash = (try parser.take(32))[0..32].*;
        const next_id = try parser.int(u64);
        const count = try parser.int(u32);
        if (next_id == 0 or count > parser.remaining.len / 45) return error.BadFormat;
        const indexes = try temp.alloc(indexing.Index, count);
        for (indexes) |*idx| idx.* = try indexing.Index.read(temp, &parser);
        try parser.done();
        return .{ .rows = try Table.open(self.store, row_hash), .next_id = next_id, .indexes = indexes };
    }

    pub fn putBatch(self: *IndexedTable, rows: []const Input) Error!void {
        return self.mutate(Input, rows, null);
    }

    /// If supplied, ids receives the stable internal row ID for each upsert.
    /// Deletes of missing keys produce null. Outputs are written on success.
    pub fn applyBatch(self: *IndexedTable, edits: []const Change, ids: ?[]?u64) Error!void {
        if (ids != null and ids.?.len != edits.len) return error.InvalidValue;
        return self.mutate(Change, edits, ids);
    }

    pub fn lookupId(self: IndexedTable, key: []const Value) Error!?u64 {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const state = try self.load(storage, temp);
        const layout = try schema.load(storage, temp, state.rows.state.definition);
        const primary = if (state.primary()) |idx| try KV.open(self.store, idx.root) else null;
        const id = (try resolveId(state, layout, temp, storage, primary, key)) orelse return null;
        if (primary == null and !try state.rows.readRow(storage, temp, layout, id, &.{}, &.{})) return null;
        return id;
    }

    pub fn get(self: IndexedTable, allocator: Allocator, key: RowKey, projection: ?[]const u32) Error!?Row {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var scratch = std.heap.ArenaAllocator.init(storage.allocator);
        defer scratch.deinit();
        const temp = scratch.allocator();
        const state = try self.load(storage, temp);
        const layout = try schema.load(storage, temp, state.rows.state.definition);
        const selected = try schema.selectFields(temp, layout, projection);
        const primary = if (key == .primary)
            if (state.primary()) |idx| try KV.open(self.store, idx.root) else null
        else
            null;
        const id = (try resolveRowKey(state, layout, temp, storage, primary, key, state.next_id)) orelse return null;
        const values = try temp.alloc(Value, selected.len);
        if (!try state.rows.readRow(storage, temp, layout, id, selected, values)) return null;
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const owned = try arena.allocator().alloc(Value, values.len);
        for (values, owned) |value, *target| target.* = try schema.copyValue(arena.allocator(), value);
        return .{ .values = owned, .arena = arena };
    }

    /// Binds named-by-ID inputs and fills missing values from schema defaults.
    pub fn materialize(self: IndexedTable, allocator: Allocator, cells: []const Cell) Error![]Value {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const state = try self.load(storage, temp);
        const layout = try schema.load(storage, temp, state.rows.state.definition);
        const supplied = try temp.alloc(?Value, layout.fields.len);
        @memset(supplied, null);
        for (cells) |cell| {
            const index = layout.find(cell.field) orelse return error.UnknownField;
            if (supplied[index] != null or !layout.fields[index].accepts(cell.value)) return error.InvalidValue;
            supplied[index] = cell.value;
        }
        const values = try allocator.alloc(Value, layout.fields.len);
        errdefer allocator.free(values);
        var initialized: usize = 0;
        errdefer for (values[0..initialized]) |value| switch (value) {
            .text => |text| allocator.free(text),
            .bytes => |bytes| allocator.free(bytes),
            else => {},
        };
        for (layout.fields, supplied, values) |field, cell, *value| {
            value.* = try schema.copyValue(allocator, cell orelse try field.missing());
            initialized += 1;
        }
        return values;
    }

    pub fn scan(self: IndexedTable, request: Query, context: ?*anyopaque, visitor: Visitor) Error!ScanStats {
        return query.scan(self, request, context, visitor);
    }

    /// Patch the first ordered match on a private snapshot. Publish via the
    /// enclosing catalog transaction before exposing the returned row.
    pub fn patchFirst(self: *IndexedTable, allocator: Allocator, request: Query, cells: []const Cell) Error!?Row {
        if (request.distinct or request.total_count or request.offset != 0 or request.limit != null or cells.len == 0) return error.InvalidQuery;
        const First = struct {
            id: ?u64 = null,
            fn visit(raw: ?*anyopaque, _: Table.Route, id: u64, _: []const Value) Error!bool {
                const first: *@This() = @ptrCast(@alignCast(raw.?));
                first.id = id;
                return false;
            }
        };
        var found = First{};
        var q = request;
        q.limit = 1;
        q.select = &.{};
        _ = try self.scan(q, &found, First.visit);
        const key = RowKey{ .internal = found.id orelse return null };
        var updated = self.*;
        try updated.applyBatch(&.{.{ .patch = .{ .key = key, .cells = cells } }}, null);
        const result = (try updated.get(allocator, key, request.select)) orelse return error.BadFormat;
        self.* = updated;
        return result;
    }

    pub fn deleteWhere(self: *IndexedTable, request: Query) Error!usize {
        return self.writeWhere(request, null);
    }

    pub fn updateWhere(self: *IndexedTable, request: Query, cells: []const Cell) Error!usize {
        return self.writeWhere(request, cells);
    }

    fn writeWhere(self: *IndexedTable, request: Query, cells: ?[]const Cell) Error!usize {
        if (request.distinct or request.total_count) return error.InvalidQuery;
        const edits = try self.store.allocator.alloc(Change, 4096);
        defer self.store.allocator.free(edits);
        var operation: BulkWrite = .{ .table = self.*, .cells = cells, .edits = edits };
        var selection = request;
        selection.select = &.{};
        const scanned = try self.scan(selection, &operation, BulkWrite.visit);
        try operation.flush();
        self.snapshot = operation.table.snapshot;
        return scanned.rows_returned;
    }

    pub fn alterSchema(self: *IndexedTable, fields: []const schema.Field) Error!void {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try self.load(storage, temp);
        for (state.indexes) |idx| {
            for (idx.definition.columns) |col| {
                const field = findField(fields, col.field) orelse return error.InvalidSchemaChange;
                if (idx.definition.name.len == 0 and field.nullable) return error.InvalidSchemaChange;
            }
            for (idx.definition.where_not_null) |field| {
                if (findField(fields, field) == null) return error.InvalidSchemaChange;
            }
        }
        try state.rows.alterSchema(fields);
        self.snapshot = try state.save(storage, temp);
    }

    pub fn addIndex(self: *IndexedTable, config: IndexConfig) Error!void {
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try self.load(storage, temp);
        for (state.indexes) |idx| {
            if (std.mem.eql(u8, idx.definition.name, config.definition.name)) return error.EntityExists;
        }
        const layout = try schema.load(storage, temp, state.rows.state.definition);
        var index = try createIndex(self.store, layout, config, false);
        var buffer = std.heap.ArenaAllocator.init(storage.allocator);
        defer buffer.deinit();
        const needed = try temp.alloc(bool, layout.fields.len);
        @memset(needed, false);
        for (index.definition.columns) |col| needed[layout.find(col.field).?] = true;
        for (index.definition.where_not_null) |field| needed[layout.find(field).?] = true;
        var selected: std.ArrayList(u32) = .empty;
        var positions: std.ArrayList(usize) = .empty;
        for (needed, layout.fields, 0..) |include, field, position| {
            if (!include) continue;
            try selected.append(temp, field.id);
            try positions.append(temp, position);
        }
        var backfill: Backfill = .{
            .definition = index,
            .layout = layout,
            .scratch = &buffer,
            .kv = try KV.open(self.store, index.root),
            .positions = positions.items,
            .row = try temp.alloc(Value, layout.fields.len),
        };
        _ = try state.rows.scan(.{ .select = selected.items }, &backfill, Backfill.visit);
        try backfill.flush();
        index.root = backfill.kv.snapshot;
        const indexes = try temp.alloc(indexing.Index, state.indexes.len + 1);
        @memcpy(indexes[0..state.indexes.len], state.indexes);
        indexes[state.indexes.len] = index;
        state.indexes = indexes;
        self.snapshot = try state.save(storage, temp);
    }

    pub fn dropIndex(self: *IndexedTable, name: []const u8) Error!void {
        if (name.len == 0) return error.InvalidName;
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try self.load(storage, temp);
        for (state.indexes, 0..) |idx, i| {
            if (std.mem.eql(u8, idx.definition.name, name)) {
                std.mem.copyForwards(indexing.Index, state.indexes[i .. state.indexes.len - 1], state.indexes[i + 1 ..]);
                state.indexes.len -= 1;
                self.snapshot = try state.save(storage, temp);
                return;
            }
        }
        return error.MissingEntity;
    }

    fn mutate(self: *IndexedTable, comptime T: type, edits: []const T, output: ?[]?u64) Error!void {
        if (edits.len == 0) return;
        var file = self.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var state = try self.load(storage, temp);
        const layout = try schema.load(storage, temp, state.rows.state.definition);
        const selected = try schema.selectFields(temp, layout, null);
        const primary_index = state.primary();
        const primary = if (primary_index) |idx| try KV.open(self.store, idx.root) else null;
        const original_next = state.next_id;
        var seen: std.AutoHashMapUnmanaged(u64, void) = .empty;
        const fresh = try temp.alloc(std.StringHashMapUnmanaged(u64), state.indexes.len);
        @memset(fresh, .empty);
        const lookups = try temp.alloc(?KV, state.indexes.len);
        @memset(lookups, null);
        if (primary) |kv| lookups[0] = kv;
        var changes: std.ArrayList(Table.Change) = .empty;
        const before = try temp.alloc(?[]Value, edits.len);
        const results = if (output != null) try temp.alloc(?u64, edits.len) else null;

        for (edits, 0..) |edit, i| {
            const operation: Change = if (T == Input) .{ .put = edit } else edit;
            var proposed: ?struct { index: usize, key: []const u8 } = null;
            const old_id = switch (operation) {
                .delete => |key| try resolveRowKey(state, layout, temp, storage, primary, key, original_next),
                .patch => |patch| try resolveRowKey(state, layout, temp, storage, primary, patch.key, original_next),
                .put => |input| blk: {
                    try schema.validate(layout, input.values);
                    if (input.rules.len > 0 and (input.merge != null or input.on_conflict != .update)) return error.InvalidQuery;
                    for (input.rules, 0..) |rule, j| {
                        if (layout.find(rule.field) == null) return error.UnknownField;
                        for (input.rules[0..j]) |other| if (other.field == rule.field) return error.InvalidQuery;
                    }
                    const index = if (input.conflict_index) |name|
                        findUnique(state.indexes, name) orelse return error.InvalidQuery
                    else if (primary_index != null) @as(usize, 0) else break :blk null;
                    const encoded = (try state.indexes[index].key(temp, layout, input.values, 0)) orelse break :blk null;
                    if (!encoded.unique) break :blk null;
                    if (lookups[index] == null) lookups[index] = try KV.open(self.store, state.indexes[index].root);
                    if (try idForKey(lookups[index].?, storage, temp, encoded.bytes)) |id| break :blk id;
                    if (fresh[index].get(encoded.bytes)) |id| {
                        if (input.on_conflict == .ignore) break :blk id;
                        return error.DuplicateKey;
                    }
                    proposed = .{ .index = index, .key = encoded.bytes };
                    break :blk null;
                },
            };

            if (results) |ids| ids[i] = old_id;
            var values = switch (operation) {
                .delete => if (old_id == null) continue else null,
                .patch => if (old_id == null) continue else null,
                .put => |input| blk: {
                    if (old_id != null) switch (input.on_conflict) {
                        .ignore => continue,
                        .fail => return error.UniqueViolation,
                        .update => {},
                    };
                    break :blk input.values;
                },
            };
            const id = old_id orelse next: {
                const new = state.next_id;
                state.next_id = std.math.add(u64, new, 1) catch return error.InvalidValue;
                break :next new;
            };
            if ((try seen.getOrPut(temp, id)).found_existing) return error.DuplicateKey;
            if (proposed) |target| try fresh[target.index].put(temp, target.key, id);
            if (results) |ids| ids[i] = id;
            before[changes.items.len] = null;
            if (id < original_next) {
                const prior = try temp.alloc(Value, selected.len);
                const exists = try state.rows.readRow(storage, temp, layout, id, selected, prior);
                if (!exists) {
                    if (results) |ids| ids[i] = null;
                    continue;
                }
                before[changes.items.len] = prior;
                switch (operation) {
                    .patch => |patch| values = try patchValues(temp, layout, prior, patch.cells),
                    .put => |input| if (input.merge) |merge| {
                        const updated = try temp.dupe(Value, prior);
                        try merge.apply(merge.context, prior, input.values, updated);
                        try schema.validate(layout, updated);
                        values = updated;
                    } else if (input.rules.len > 0) {
                        const updated = try temp.dupe(Value, prior);
                        for (input.rules) |rule| {
                            const pos = layout.find(rule.field).?;
                            updated[pos] = try rule.evaluate(prior[pos], input.values[pos]);
                        }
                        try schema.validate(layout, updated);
                        values = updated;
                    },
                    .delete => {},
                }
            }
            try changes.append(temp, .{ .id = id, .values = values });
        }
        if (changes.items.len != 0) {
            for (state.indexes) |*idx| try updateIndex(self.store, storage, idx, layout, changes.items, before[0..changes.items.len]);
            try state.rows.applyBatch(changes.items);
            self.snapshot = try state.save(storage, temp);
        }
        if (output) |ids| @memcpy(ids, results.?);
    }
};

fn patchValues(temp: Allocator, layout: schema.Layout, prior: []const Value, cells: []const IndexedTable.Cell) Error![]const Value {
    const updated = try temp.dupe(Value, prior);
    var supplied: std.AutoHashMapUnmanaged(u32, void) = .empty;
    for (cells) |cell| {
        const column_id = layout.find(cell.field) orelse return error.UnknownField;
        if (!layout.fields[column_id].accepts(cell.value)) return error.InvalidValue;
        if ((try supplied.getOrPut(temp, cell.field)).found_existing) return error.DuplicateKey;
        updated[column_id] = cell.value;
    }
    return updated;
}

const BulkWrite = struct {
    table: IndexedTable,
    cells: ?[]const IndexedTable.Cell,
    edits: []IndexedTable.Change,
    used: usize = 0,

    fn visit(raw: ?*anyopaque, _: Table.Route, id: u64, _: []const Value) Error!bool {
        const self: *BulkWrite = @ptrCast(@alignCast(raw.?));
        const key: IndexedTable.RowKey = .{ .internal = id };
        self.edits[self.used] = if (self.cells) |cells|
            .{ .patch = .{ .key = key, .cells = cells } }
        else
            .{ .delete = key };
        self.used += 1;
        if (self.used == self.edits.len) try self.flush();
        return true;
    }

    fn flush(self: *BulkWrite) Error!void {
        try self.table.applyBatch(self.edits[0..self.used], null);
        self.used = 0;
    }
};

fn findUnique(indexes: []const indexing.Index, name: []const u8) ?usize {
    for (indexes, 0..) |idx, i| {
        if (idx.definition.unique and std.mem.eql(u8, idx.definition.name, name)) return i;
    }
    return null;
}

fn findField(fields: []const schema.Field, id: u32) ?schema.Field {
    for (fields) |field| if (field.id == id) return field;
    return null;
}

fn createIndex(store: *Store, layout: schema.Layout, config: indexing.Config, primary: bool) Error!indexing.Index {
    try indexing.Index.validate(config.definition, layout, primary);
    const kv = try KV.create(store, config.partitions);
    return .{ .definition = config.definition, .root = kv.snapshot };
}

fn resolveId(state: State, layout: schema.Layout, temp: Allocator, storage: *Store, primary: ?KV, values: []const Value) Error!?u64 {
    const idx = state.primary() orelse {
        if (values.len != 1 or values[0] != .uint) return error.InvalidValue;
        return if (values[0].uint < state.next_id and values[0].uint != 0) values[0].uint else null;
    };
    if (values.len != idx.definition.columns.len) return error.InvalidValue;
    var bytes: format.Bytes = .empty;
    for (values, idx.definition.columns) |value, col| {
        if (!layout.fields[layout.find(col.field).?].accepts(value)) return error.InvalidValue;
        try col.append(temp, &bytes, value);
    }
    return idForKey(primary.?, storage, temp, bytes.items);
}

fn resolveRowKey(state: State, layout: schema.Layout, temp: Allocator, storage: *Store, primary: ?KV, key: IndexedTable.RowKey, original_next: u64) Error!?u64 {
    return switch (key) {
        .primary => |values| resolveId(state, layout, temp, storage, primary, values),
        .internal => |id| if (id != 0 and id < original_next) id else null,
    };
}

fn idForKey(kv: KV, storage: *Store, temp: Allocator, key: []const u8) Error!?u64 {
    const contents = (try kv.getWithStore(storage, temp, key)) orelse return null;
    defer temp.free(contents);
    if (contents.len != 8) return error.BadFormat;
    return try format.read(u64, contents);
}

const IndexEdit = struct { removed: bool = false, id: ?u64 = null, unique: bool = false };

fn updateIndex(store: *Store, storage: *Store, idx: *indexing.Index, layout: schema.Layout, changes: []const Table.Change, before: []const ?[]Value) Error!void {
    var arena = std.heap.ArenaAllocator.init(storage.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    var edits: std.StringHashMapUnmanaged(IndexEdit) = .empty;
    for (changes, before) |change, old| {
        const old_key = if (old) |row| try idx.key(temp, layout, row, change.id) else null;
        const new_key = if (change.values) |row| try idx.key(temp, layout, row, change.id) else null;
        if (old_key != null and new_key != null and std.mem.eql(u8, old_key.?.bytes, new_key.?.bytes)) continue;
        if (old_key) |encoded| {
            const entry = try edits.getOrPut(temp, encoded.bytes);
            if (!entry.found_existing) entry.value_ptr.* = .{};
            entry.value_ptr.removed = true;
        }
        if (new_key) |encoded| {
            const entry = try edits.getOrPut(temp, encoded.bytes);
            if (!entry.found_existing) entry.value_ptr.* = .{};
            if (entry.value_ptr.id != null) return error.UniqueViolation;
            entry.value_ptr.id = change.id;
            entry.value_ptr.unique = encoded.unique;
        }
    }
    if (edits.count() == 0) return;
    var kv = try KV.open(store, idx.root);
    const writes = try temp.alloc(KV.Change, edits.count());
    const ids = try temp.alloc([8]u8, writes.len);
    var iterator = edits.iterator();
    for (writes, ids) |*write, *id_bytes| {
        const entry = iterator.next().?;
        const edit = entry.value_ptr.*;
        if (edit.id) |id| {
            if (edit.unique and !edit.removed and (try idForKey(kv, storage, temp, entry.key_ptr.*)) != null) return error.UniqueViolation;
            format.write(u64, id_bytes, id);
        }
        write.* = .{ .key = entry.key_ptr.*, .value = if (edit.id != null) id_bytes else null };
    }
    try kv.applyBatch(writes);
    idx.root = kv.snapshot;
}

const Backfill = struct {
    definition: indexing.Index,
    layout: schema.Layout,
    scratch: *std.heap.ArenaAllocator,
    kv: KV,
    positions: []const usize,
    row: []Value,
    keys: std.StringHashMapUnmanaged([8]u8) = .empty,

    fn visit(raw: ?*anyopaque, _: Table.Route, id: u64, row: []const Value) Error!bool {
        const self: *Backfill = @ptrCast(@alignCast(raw.?));
        const temp = self.scratch.allocator();
        for (self.positions, row) |pos, value| self.row[pos] = value;
        const key = (try self.definition.key(temp, self.layout, self.row, id)) orelse return true;
        const entry = try self.keys.getOrPut(temp, key.bytes);
        if (entry.found_existing) return error.UniqueViolation;
        format.write(u64, entry.value_ptr, id);
        if (self.keys.count() == 4096) try self.flush();
        return true;
    }

    fn flush(self: *Backfill) Error!void {
        if (self.keys.count() == 0) return;
        const temp = self.scratch.allocator();
        var file = self.kv.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else self.kv.store;
        const batch = try temp.alloc(KV.Input, self.keys.count());
        var items = self.keys.iterator();
        for (batch) |*write| {
            const entry = items.next().?;
            // Non-unique keys already include the stable row ID.
            if (self.definition.definition.unique and (try idForKey(self.kv, storage, temp, entry.key_ptr.*)) != null) return error.UniqueViolation;
            write.* = .{ .key = entry.key_ptr.*, .value = entry.value_ptr };
        }
        try self.kv.putBatch(batch);
        _ = self.scratch.reset(.{ .retain_with_limit = 64 * 1024 });
        self.keys = .empty;
    }
};

test "patchFirst rejects ambiguous pagination and missing cells before touching the table" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    var table = try IndexedTable.create(&store, .{ .table = .{ .partition_width = 1 } }, &.{.{ .id = 1, .name = "n", .kind = .int }});
    const patch = [_]IndexedTable.Cell{.{ .field = 1, .value = .{ .int = 1 } }};
    try t.expectError(error.InvalidQuery, table.patchFirst(t.allocator, .{ .offset = 1 }, &patch));
    try t.expectError(error.InvalidQuery, table.patchFirst(t.allocator, .{}, &.{}));
    try t.expect(try table.patchFirst(t.allocator, .{}, &patch) == null);
}
