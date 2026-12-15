//! Move an ordered batch between two stores in the same catalog. Both roots
//! and the operation receipt become visible in a single head publication.
const std = @import("std");
const catalog = @import("catalog.zig");
const Table = @import("../table/indexed.zig").IndexedTable;
const Route = @import("../storage/directory.zig").Route;
const schema = @import("../entities/schema.zig");
const format = @import("../storage/format.zig");
const tuple = @import("../storage/tuple.zig");
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;

pub const Archive = struct {
    entity: []const u8,
    target_store: []const u8,
    /// Dedicated KV entity in the source store.
    receipts: []const u8,
    operation_id: []const u8,
    timestamp: u32,
    id: u32,
    limit: u32,

    fn validate(self: Archive, source: catalog.Scope) Error!void {
        if (self.operation_id.len == 0 or self.limit == 0 or self.timestamp == self.id or std.mem.eql(u8, source.store, self.target_store)) return error.InvalidQuery;
    }

    pub fn run(self: Archive, cat: *catalog.Catalog, source: catalog.Scope) Error!u32 {
        try self.validate(source);
        var tx = try cat.begin(source);
        defer tx.deinit();
        const temp = tx.arena.allocator();
        var receipts = try tx.kv(self.receipts);
        const signature = try tuple.encode(temp, &.{
            .{ .text = self.entity }, .{ .text = self.target_store }, .{ .unsigned = self.timestamp }, .{ .unsigned = self.id }, .{ .unsigned = self.limit },
        });
        if (try receipts.get(temp, self.operation_id)) |saved| {
            if (saved.len < 4) return error.BadFormat;
            if (!std.mem.eql(u8, saved[4..], signature)) return error.Conflict;
            return format.read(u32, saved);
        }
        var hot = try tx.indexedTable(self.entity);
        const target = catalog.Scope{ .tenant = source.tenant, .module = source.module, .store = self.target_store };
        var cold = try (try cat.view(target)).indexedTable(self.entity);
        var file = cat.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else cat.store;
        const from = try hot.load(storage, temp);
        const to = try cold.load(storage, temp);
        if (!std.mem.eql(u8, &from.rows.state.definition, &to.rows.state.definition)) return error.InvalidSchema;
        const layout = try schema.load(storage, temp, from.rows.state.definition);
        const ts = layout.fields[layout.find(self.timestamp) orelse return error.UnknownField];
        if (ts.nullable or (ts.kind != .int and ts.kind != .uint)) return error.InvalidSchema;
        for ([_]@TypeOf(from){ from, to }) |state| {
            const primary = state.primary() orelse return error.InvalidSchema;
            const cols = primary.definition.columns;
            if (cols.len != 1 or cols[0].field != self.id or cols[0].json_path.len != 0 or cols[0].collation != .binary) return error.InvalidSchema;
        }
        var batch = Batch{ .temp = temp };
        _ = try hot.scan(.{ .order_by = &.{ .{ .field = self.timestamp }, .{ .field = self.id } }, .limit = self.limit }, &batch, Batch.visit);
        if (batch.insert.items.len > 0) {
            try cold.putBatch(batch.insert.items);
            try hot.applyBatch(batch.remove.items, null);
            try tx.stageIndexedTable(self.entity, hot);
            try tx.stageSiblingTable(source, self.target_store, self.entity, cold);
        }
        const count = try format.length(batch.insert.items.len);
        const receipt = try temp.alloc(u8, 4 + signature.len);
        format.write(u32, receipt, count);
        @memcpy(receipt[4..], signature);
        try receipts.put(self.operation_id, receipt);
        try tx.stageKV(self.receipts, receipts);
        _ = try tx.commit();
        return count;
    }
};

const Batch = struct {
    temp: Allocator,
    insert: std.ArrayList(Table.Input) = .empty,
    remove: std.ArrayList(Table.Change) = .empty,
    fn visit(ptr: ?*anyopaque, _: Route, id: u64, row: []const schema.Value) Error!bool {
        const self: *Batch = @ptrCast(@alignCast(ptr.?));
        const copy = try self.temp.alloc(schema.Value, row.len);
        for (copy, row) |*out, v| out.* = try schema.copyValue(self.temp, v);
        try self.insert.append(self.temp, .{ .values = copy, .on_conflict = .fail });
        try self.remove.append(self.temp, .{ .delete = .{ .internal = id } });
        return true;
    }
};

test "archive rejects aliasing the source, missing operation ids and invalid limits" {
    const t = std.testing;
    const source = catalog.Scope{ .tenant = "A", .module = "logs", .store = "hot" };
    var op = Archive{ .entity = "e", .receipts = "m", .operation_id = "a", .timestamp = 1, .id = 2, .limit = 1, .target_store = "hot" };
    try t.expectError(error.InvalidQuery, op.validate(source));
    op.target_store = "cold";
    try op.validate(source);
    op.limit = 0;
    try t.expectError(error.InvalidQuery, op.validate(source));
    op.limit = 3;
    op.operation_id = "";
    try t.expectError(error.InvalidQuery, op.validate(source));
}
