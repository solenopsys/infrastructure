const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const tuple = @import("../storage/tuple.zig");
const tree = @import("../storage/tree.zig");
const KV = @import("../kv/kv.zig").KV;
const Table = @import("../table/table.zig").Table;
const IndexedTable = @import("../table/indexed.zig").IndexedTable;
const Field = @import("../entities/schema.zig").Field;
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const Hash = blocks.Hash;
const Store = blocks.Store;

pub const Head = @import("head.zig").Head;

pub const Scope = struct {
    tenant: []const u8,
    module: []const u8,
    store: []const u8,

    fn fields(self: Scope) Error![3]tuple.Part {
        for ([_][]const u8{ self.tenant, self.module, self.store }) |name| try validName(name);
        return .{ .{ .text = self.tenant }, .{ .text = self.module }, .{ .text = self.store } };
    }
};

const Kind = enum(u8) { kv = 1, table = 2, migration = 3, indexed_table = 4 };

const Entry = struct {
    kind: Kind,
    root: Hash,

    fn encode(self: Entry) [33]u8 {
        var bytes: [33]u8 = undefined;
        bytes[0] = @backingInt(self.kind);
        @memcpy(bytes[1..33], &self.root);
        return bytes;
    }

    fn decode(bytes: []const u8) Error!Entry {
        if (bytes.len != 33) return error.BadFormat;
        return .{ .kind = try format.tag(Kind, bytes[0]), .root = bytes[1..33].* };
    }
};

pub const Catalog = struct {
    store: *Store,
    head: ?Head,
    snapshot: Hash,
    root: ?Hash,
    uncertain: bool = false,

    pub fn create(store: *Store, head: ?Head) Error!Catalog {
        var file = store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else store;
        const snapshot = try saveRoot(storage, null);
        try storage.flush();
        if (head) |durable| try durable.publish(null, snapshot);
        return .{ .store = store, .head = head, .snapshot = snapshot, .root = null };
    }

    pub fn open(store: *Store, head: Head) Error!Catalog {
        const snapshot = (try head.read()) orelse return error.MissingCatalog;
        return .{ .store = store, .head = head, .snapshot = snapshot, .root = try loadRoot(store, snapshot) };
    }

    /// The embedding owner atomically publishes this catalog with its own watermark.
    pub fn fromSnapshot(store: *Store, snapshot: Hash) Error!Catalog {
        return .{ .store = store, .head = null, .snapshot = snapshot, .root = try loadRoot(store, snapshot) };
    }

    pub fn view(self: Catalog, scope: Scope) Error!View {
        if (self.uncertain) return error.CommitUncertain;
        return .{ .store = self.store, .root = self.root, .fields = try scope.fields() };
    }

    pub fn viewSnapshot(store: *Store, snapshot: Hash, scope: Scope) Error!View {
        return .{ .store = store, .root = try loadRoot(store, snapshot), .fields = try scope.fields() };
    }

    pub fn begin(self: *Catalog, scope: Scope) Error!Transaction {
        if (self.uncertain) return error.CommitUncertain;
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        errdefer arena.deinit();
        const prefix = try tuple.encode(arena.allocator(), &(try scope.fields()));
        return .{
            .catalog = self,
            .base = self.snapshot,
            .root = self.root,
            .arena = arena,
            .prefix = prefix,
        };
    }
};

pub const View = struct {
    store: *Store,
    root: ?Hash,
    fields: [3]tuple.Part,

    pub fn kv(self: View, name: []const u8) Error!KV {
        const entry = try self.lookup(name, .kv);
        return KV.open(self.store, entry.root);
    }

    pub fn table(self: View, name: []const u8) Error!Table {
        const entry = try self.lookup(name, .table);
        return Table.open(self.store, entry.root);
    }

    pub fn indexedTable(self: View, name: []const u8) Error!IndexedTable {
        return IndexedTable.open(self.store, (try self.lookup(name, .indexed_table)).root);
    }

    pub fn hasMigration(self: View, id: []const u8) Error!bool {
        try validName(id);
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var bytes: format.Bytes = .empty;
        try tuple.append(&bytes, temp, &self.fields);
        try tuple.append(&bytes, temp, &.{.{ .bytes = id }});
        const entry = (try lookupEntry(self.store, self.root, bytes.items)) orelse return false;
        if (entry.kind != .migration) return error.BadFormat;
        return true;
    }

    fn lookup(self: View, name: []const u8, kind: Kind) Error!Entry {
        try validName(name);
        var arena = std.heap.ArenaAllocator.init(self.store.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        var bytes: format.Bytes = .empty;
        try tuple.append(&bytes, temp, &self.fields);
        try tuple.append(&bytes, temp, &.{.{ .text = name }});
        return expectKind(try lookupEntry(self.store, self.root, bytes.items), kind);
    }
};

pub const Transaction = struct {
    catalog: *Catalog,
    base: Hash,
    root: ?Hash,
    arena: std.heap.ArenaAllocator,
    prefix: []const u8,
    writes: std.StringHashMapUnmanaged(?[33]u8) = .empty,
    closed: bool = false,
    migrating: bool = false,

    pub fn deinit(self: *Transaction) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn rollback(self: *Transaction) void {
        self.closed = true;
    }

    pub fn kv(self: *Transaction, name: []const u8) Error!KV {
        const entry = try expectKind(try self.lookup(name), .kv);
        return KV.open(self.catalog.store, entry.root);
    }

    pub fn table(self: *Transaction, name: []const u8) Error!Table {
        const entry = try expectKind(try self.lookup(name), .table);
        return Table.open(self.catalog.store, entry.root);
    }

    pub fn indexedTable(self: *Transaction, name: []const u8) Error!IndexedTable {
        const entry = try expectKind(try self.lookup(name), .indexed_table);
        return IndexedTable.open(self.catalog.store, entry.root);
    }

    pub fn createIndexedTable(self: *Transaction, name: []const u8, options: IndexedTable.Options, fields: []const Field) Error!IndexedTable {
        if (try self.lookup(name) != null) return error.EntityExists;
        const entity = try IndexedTable.create(self.catalog.store, options, fields);
        try self.stageIndexedTable(name, entity);
        return entity;
    }

    pub fn stageIndexedTable(self: *Transaction, name: []const u8, entity: IndexedTable) Error!void {
        if (entity.store != self.catalog.store) return error.WrongRepresentation;
        return self.stage(name, .{ .kind = .indexed_table, .root = entity.snapshot });
    }

    /// Archive only into an existing sibling in this tenant and module.
    pub fn stageSiblingTable(self: *Transaction, source: Scope, target_store: []const u8, name: []const u8, entity: IndexedTable) Error!void {
        try self.requireOpen();
        const temp = self.arena.allocator();
        const expected = try tuple.encode(temp, &(try source.fields()));
        if (!std.mem.eql(u8, self.prefix, expected)) return error.InvalidName;
        var target = source;
        target.store = target_store;
        const original = self.prefix;
        self.prefix = try tuple.encode(temp, &(try target.fields()));
        defer self.prefix = original;
        _ = try expectKind(try self.lookup(name), .indexed_table);
        try self.stageIndexedTable(name, entity);
    }

    pub fn createKV(self: *Transaction, name: []const u8, options: KV.Options) Error!KV {
        if (try self.lookup(name) != null) return error.EntityExists;
        const entity = try KV.create(self.catalog.store, options);
        try self.stageKV(name, entity);
        return entity;
    }

    pub fn createTable(self: *Transaction, name: []const u8, options: Table.Options, fields: []const Field) Error!Table {
        if (try self.lookup(name) != null) return error.EntityExists;
        const entity = try Table.create(self.catalog.store, options, fields);
        try self.stageTable(name, entity);
        return entity;
    }

    pub fn stageKV(self: *Transaction, name: []const u8, entity: KV) Error!void {
        if (entity.store != self.catalog.store) return error.WrongRepresentation;
        return self.stage(name, .{ .kind = .kv, .root = entity.snapshot });
    }

    pub fn stageTable(self: *Transaction, name: []const u8, entity: Table) Error!void {
        if (entity.store != self.catalog.store) return error.WrongRepresentation;
        return self.stage(name, .{ .kind = .table, .root = entity.snapshot });
    }

    pub fn drop(self: *Transaction, name: []const u8) Error!void {
        return self.stage(name, null);
    }

    pub const Migration = *const fn (*Transaction, ?*anyopaque) Error!void;

    /// Applies a migration once per scope. Its marker and data changes are
    /// committed together, so a rolled back migration can be retried.
    pub fn applyMigration(self: *Transaction, id: []const u8, context: ?*anyopaque, run: Migration) Error!bool {
        try self.requireOpen();
        if (self.migrating) return error.MigrationInProgress;
        try validName(id);
        errdefer self.rollback();
        const key = try scopedKey(self.arena.allocator(), self.prefix, .{ .bytes = id });
        if (try self.lookupKey(key)) |entry| {
            if (entry.kind != .migration) return error.BadFormat;
            return false;
        }
        self.migrating = true;
        defer self.migrating = false;
        try run(self, context);
        try self.requireOpen();
        const marker: Entry = .{ .kind = .migration, .root = @splat(0) };
        try self.writes.put(self.arena.allocator(), key, marker.encode());
        return true;
    }

    pub fn commit(self: *Transaction) Error!Hash {
        try self.requireOpen();
        if (self.migrating) return error.MigrationInProgress;
        const catalog = self.catalog;
        if (catalog.uncertain) return error.CommitUncertain;
        if (!std.mem.eql(u8, &self.base, &catalog.snapshot)) return error.Conflict;

        var file = catalog.store.fileSession();
        defer if (file) |*session| session.deinit();
        const storage = if (file) |*session| session else catalog.store;
        var arena = std.heap.ArenaAllocator.init(storage.allocator);
        defer arena.deinit();
        const temp = arena.allocator();
        const updates = try temp.alloc(tree.Write, self.writes.count());
        var entries = self.writes.iterator();
        for (updates) |*write| {
            const entry = entries.next().?;
            write.* = .{ .key = entry.key_ptr.*, .value = if (entry.value_ptr.*) |*value| value else null };
        }
        std.mem.sortUnstable(tree.Write, updates, {}, struct {
            fn lessThan(_: void, a: tree.Write, b: tree.Write) bool {
                return std.mem.order(u8, a.key, b.key) == .lt;
            }
        }.lessThan);
        const root = try tree.setBatch(storage, temp, self.root, updates);
        const snapshot = try saveRoot(storage, root);
        try storage.flush();
        if (catalog.head) |head| {
            head.publish(self.base, snapshot) catch |failure| {
                if (failure == error.CommitUncertain) {
                    catalog.uncertain = true;
                    self.closed = true;
                }
                return failure;
            };
        }
        catalog.root = root;
        catalog.snapshot = snapshot;
        self.closed = true;
        return snapshot;
    }

    fn stage(self: *Transaction, name: []const u8, entry: ?Entry) Error!void {
        try self.requireOpen();
        try validName(name);
        const key = try scopedKey(self.arena.allocator(), self.prefix, .{ .text = name });
        try self.writes.put(self.arena.allocator(), key, if (entry) |value| value.encode() else null);
    }

    fn lookup(self: *Transaction, name: []const u8) Error!?Entry {
        try self.requireOpen();
        var arena = std.heap.ArenaAllocator.init(self.catalog.store.allocator);
        defer arena.deinit();
        try validName(name);
        const key = try scopedKey(arena.allocator(), self.prefix, .{ .text = name });
        return self.lookupKey(key);
    }

    fn lookupKey(self: *Transaction, key: []const u8) Error!?Entry {
        if (self.writes.get(key)) |value| {
            return if (value) |bytes| try Entry.decode(&bytes) else null;
        }
        return lookupEntry(self.catalog.store, self.root, key);
    }

    fn requireOpen(self: Transaction) Error!void {
        if (self.closed) return error.TransactionClosed;
    }
};

fn expectKind(entry: ?Entry, expected: Kind) Error!Entry {
    const found = entry orelse return error.MissingEntity;
    if (found.kind != expected) return error.WrongRepresentation;
    return found;
}

fn lookupEntry(store: *Store, root: ?Hash, key: []const u8) Error!?Entry {
    var file = store.fileSession();
    defer if (file) |*session| session.deinit();
    const storage = if (file) |*session| session else store;
    const found = (try tree.get(storage, root, key)) orelse return null;
    return try Entry.decode(found);
}

fn scopedKey(allocator: Allocator, prefix: []const u8, part: tuple.Part) Error![]const u8 {
    var key: format.Bytes = .empty;
    try key.appendSlice(allocator, prefix);
    try tuple.append(&key, allocator, &.{part});
    return key.items;
}

fn validName(name: []const u8) Error!void {
    if (name.len == 0 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidName;
}

fn saveRoot(store: *Store, root: ?Hash) Error!Hash {
    if (root) |hash| return store.put(.catalog_snapshot, &hash);
    return store.put(.catalog_snapshot, &.{});
}

fn loadRoot(store: *Store, snapshot: Hash) Error!?Hash {
    const leased = try store.lease(snapshot);
    defer leased.release(store.allocator);
    if (leased.view.kind != .catalog_snapshot) return error.BadFormat;
    const bytes = leased.view.payload;
    if (bytes.len == 0) return null;
    if (bytes.len != @sizeOf(Hash)) return error.BadFormat;
    return bytes[0..@sizeOf(Hash)].*;
}

test "sibling staging rejects forged source and preserves transaction prefix" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    var catalog = try Catalog.create(&store, null);
    const here = Scope{ .tenant = "A", .module = "logs", .store = "hot" };
    var tx = try catalog.begin(here);
    defer tx.deinit();
    const local = try tx.createIndexedTable("items", .{ .table = .{ .partition_width = 2 } }, &.{.{ .id = 1, .name = "time", .kind = .int }});
    var forged = here;
    forged.tenant = "B";
    try t.expectError(error.InvalidName, tx.stageSiblingTable(forged, "cold", "items", local));
    try t.expectError(error.MissingEntity, tx.stageSiblingTable(here, "cold", "items", local));
    try t.expectEqual(local.snapshot, (try tx.indexedTable("items")).snapshot);
}
