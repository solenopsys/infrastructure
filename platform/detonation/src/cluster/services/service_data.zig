//! One sharded KV root per (service, entity). The host supplies the service name.
const std = @import("std");
const db = @import("behemoth");
pub const sql = @import("service_sql.zig");
pub const columns = @import("service_columns.zig");
const tables = @import("service_tables.zig");
const kv = @import("../replicated_kv.zig");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
pub const prefix = "\x00service/";
const Filter = struct { field: []const u8, equals: []const u8 = "", contains: []const u8 = "" };
pub const Op = enum { sqlRead, sqlWrite, createColumns, appendColumns, sealColumns, scanColumns, insert, get, scan, readRows, commitRows, readBlock, commitBlock };
pub const Query = struct {
    entity: []const u8,
    op: Op,
    key: []const u8 = "",
    prefix: []const u8 = "",
    operationId: []const u8 = "",
    value: std.json.Value = .null,
    schemas: std.json.Value = .null,
    filter: ?Filter = null,
    now: i64 = 0,
    offset: u32 = 0,
    limit: u32 = 10,

    pub fn columnQuery(q: Query) bool {
        return switch (q.op) {
            .createColumns, .appendColumns, .sealColumns, .scanColumns => true,
            else => false,
        };
    }

    pub fn writes(q: Query) bool {
        return q.op == .sqlWrite or (q.columnQuery() and q.op != .scanColumns) or q.op == .insert or q.op == .commitRows or q.op == .commitBlock;
    }

    pub fn validate(q: Query) !void {
        if (!nameValid(q.entity)) return error.Invalid;
        if (q.op == .sqlRead or q.op == .sqlWrite) return sql.validate(q);
        if (q.columnQuery()) return columns.validate(q);
        if (q.op == .commitRows) {
            try tables.validate(q.schemas);
            if (q.value != .object or q.value.object.count() == 0) return error.Invalid;
            for (q.value.object.keys()) |name| if (!nameValid(name)) return error.Invalid;
        }
        if (q.op != .readBlock and q.op != .readRows and q.op != .scan and (q.key.len == 0 or q.key.len > 128 or q.key[0] == 0)) return error.Invalid;
        if (q.prefix.len > 128 or (q.prefix.len != 0 and q.prefix[0] == 0)) return error.Invalid;
        if (q.op == .insert and (q.operationId.len == 0 or q.operationId.len > 128 or q.value != .object)) return error.Invalid;
        if (q.limit > 100 or q.offset > 1000000) return error.Invalid;
    }
};
pub fn nameValid(name: []const u8) bool {
    if (name.len == 0 or name.len > 64) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return false;
    return true;
}
pub fn scope(buf: []u8, service: []const u8, entity: []const u8) ![]const u8 {
    if (!nameValid(service) or !nameValid(entity)) return error.Invalid;
    return std.fmt.bufPrint(buf, prefix ++ "{s}/{s}", .{ service, entity });
}
pub fn packet(buf: []u8, root: []const u8, q: Query) ![]const u8 {
    const cmd: kv.Command = if (q.writes()) .insert_document else .get;
    buf[0] = @backingInt(cmd);
    std.mem.writeInt(u16, buf[1..3], @intCast(root.len), .little);
    var w = Writer.fixed(buf[3..]);
    try w.writeAll(root);
    if (q.op == .commitBlock) {
        var bytes: [4096]u8 = undefined;
        var bounded = Writer.fixed(&bytes);
        try std.json.Stringify.value(q.value, .{}, &bounded);
    }
    if (q.writes()) try std.json.Stringify.value(q, .{}, &w);
    return buf[0 .. 3 + w.end];
}
pub fn open(state: *kv.State, root: []const u8, a: Allocator) !?db.KV {
    const bytes = (try state.kv.get(a, root)) orelse return null;
    defer a.free(bytes);
    if (bytes.len != 32) return error.BadFormat;
    return try db.KV.open(&state.store, bytes[0..32].*);
}
fn receiptKey(a: Allocator, q: Query) ![]const u8 {
    return std.mem.concat(a, u8, &.{ "\x00r", q.operationId });
}
fn hash(bytes: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return digest;
}
// Small document services share the replicated head registry. Only the
// VSR revision and SHA-256 live in the registry. Each replica persists
// the identical padded JSON block before publishing the new head.
fn pointerKey(a: Allocator, root: []const u8) ![]const u8 {
    return std.mem.concat(a, u8, &.{ root, "/block" });
}
pub fn blockHead(state: *kv.State, root: []const u8, a: Allocator) !u64 {
    const pointer = (try state.kv.get(a, try pointerKey(a, root))) orelse return 0;
    if (pointer.len != 40) return error.BadFormat;
    return std.mem.readInt(u64, pointer[0..8], .little);
}
pub fn apply(state: *kv.State, root: []const u8, payload: []const u8, op: u64) !void {
    var arena = std.heap.ArenaAllocator.init(state.volume.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const q = try std.json.parseFromSliceLeaky(Query, a, payload, .{});
    try q.validate();
    if (!q.writes() or !std.mem.startsWith(u8, root, prefix)) return error.Invalid;
    if (q.op == .commitBlock) {
        const expected = std.fmt.parseInt(u64, q.key, 10) catch return error.Invalid;
        if (try blockHead(state, root, a) != expected) return;
        const store = state.service_blocks orelse return error.Invalid;
        var bytes: [4096]u8 = @splat(0);
        var w = Writer.fixed(&bytes);
        std.json.Stringify.value(q.value, .{}, &w) catch return error.Invalid;
        const digest = hash(&bytes);
        try store.put(store.context, digest, &bytes);
        var pointer: [40]u8 = undefined;
        std.mem.writeInt(u64, pointer[0..8], op, .little);
        pointer[8..].* = digest;
        return state.kv.put(try pointerKey(a, root), &pointer);
    }
    var table = (try open(state, root, a)) orelse try db.KV.create(&state.store, .{ .shards = 2, .split_keys = &.{"m"} });
    if (q.op == .sqlWrite) {
        if (try sql.apply(a, &table, q, op)) try state.kv.put(root, &table.snapshot);
        return;
    }
    if (q.columnQuery()) {
        if (try columns.apply(a, &table, q, op)) try state.kv.put(root, &table.snapshot);
        return;
    }
    if (q.op == .commitRows) {
        // The VSR apply order decides the winner of two writers on the same head.
        const current = (try table.get(a, head_key)) orelse "0";
        if (!std.mem.eql(u8, current, q.key)) return;
        const changes = try a.alloc(db.KV.Change, q.value.object.count() + 1);
        changes[0] = .{ .key = head_key, .value = try std.fmt.allocPrint(a, "{d}", .{op}) };
        const native = std.mem.eql(u8, q.entity, "tables") or std.mem.eql(u8, q.entity, "columns");
        if (native) try tables.stage(a, &table, q.value, if (std.mem.eql(u8, q.entity, "columns")) .column else .row, q.schemas);
        var n: usize = 1;
        for (q.value.object.keys(), q.value.object.values()) |name, value| {
            if (native and std.mem.startsWith(u8, name, "r_")) continue;
            changes[n] = .{
                .key = try std.mem.concat(a, u8, &.{ row_prefix, name }),
                .value = if (value == .null) null else try std.json.Stringify.valueAlloc(a, value, .{}),
            };
            n += 1;
        }
        try table.applyBatch(changes[0..n]);
        try state.kv.put(root, &table.snapshot);
        return;
    }
    const receipt = try receiptKey(a, q);
    if (try table.get(a, receipt) != null or try table.get(a, q.key) != null) return;
    var record: [40]u8 = undefined;
    std.mem.writeInt(u64, record[0..8], op, .little);
    record[8..].* = hash(payload);
    // A descending revision index supports bounded pages without sorting in RAM.
    var index: [10]u8 = undefined;
    index[0..2].* = "\x00i".*;
    std.mem.writeInt(u64, index[2..], ~op, .big);
    const row = try std.json.Stringify.valueAlloc(a, .{ .key = q.key, .revision = try std.fmt.allocPrint(a, "{d}", .{op}), .value = q.value }, .{});
    try table.putBatch(&.{ .{ .key = q.key, .value = row }, .{ .key = &index, .value = row }, .{ .key = receipt, .value = &record } });
    try state.kv.put(root, &table.snapshot);
}
fn containsAsciiIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var ok = true;
        for (needle, 0..) |nc, j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(nc)) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

const Scan = struct {
    query: Query,
    w: *Writer,
    total: usize = 0,
    fn visit(raw: ?*anyopaque, _: db.KV.Route, _: []const u8, bytes: []const u8) db.Error!bool {
        const self: *Scan = @ptrCast(@alignCast(raw.?));
        if (self.query.filter) |f| {
            var space: [32768]u8 = undefined;
            var fixed = std.heap.FixedBufferAllocator.init(&space);
            const row = std.json.parseFromSliceLeaky(std.json.Value, fixed.allocator(), bytes, .{}) catch return error.BadFormat;
            const v = row.object.get("value").?.object.get(f.field) orelse return true;
            if (v != .string) return true;
            if (f.equals.len != 0 and !std.mem.eql(u8, v.string, f.equals)) return true;
            if (f.contains.len != 0 and !containsAsciiIgnoreCase(v.string, f.contains)) return true;
        }
        const i = self.total;
        self.total += 1;
        if (i >= self.query.offset and i - self.query.offset < self.query.limit) {
            if (i != self.query.offset) self.w.writeByte(',') catch return error.OutOfMemory;
            self.w.writeAll(bytes) catch return error.OutOfMemory;
        }
        return true;
    }
};
const head_key = "\x00h";
const row_prefix = "\x00d";
const Rows = struct {
    out: *Writer,
    first: bool = true,

    fn visit(raw: ?*anyopaque, _: db.KV.Route, key: []const u8, value: []const u8) db.Error!bool {
        const self: *Rows = @ptrCast(@alignCast(raw.?));
        if (!self.first) self.out.writeByte(',') catch return error.BlockTooLarge;
        self.first = false;
        self.out.print("\"{s}\":{s}", .{ key[row_prefix.len..], value }) catch return error.BlockTooLarge;
        return true;
    }
};

pub fn verifyCommit(state: *kv.State, root: []const u8, op: u64, a: Allocator) !void {
    const table = (try open(state, root, a)) orelse return error.Conflict;
    const current = (try table.get(a, head_key)) orelse return error.Conflict;
    if ((try std.fmt.parseInt(u64, current, 10)) != op) return error.Conflict;
}

pub fn result(state: *kv.State, root: []const u8, q: Query, a: Allocator, w: *Writer) !void {
    if (q.op == .commitBlock) return w.writeAll("true");
    if (q.op == .readBlock) {
        const head = try blockHead(state, root, a);
        try w.print("{{\"head\":\"{d}\",\"snapshot\":", .{head});
        if (head == 0) return w.writeAll("null}");
        const pointer = (try state.kv.get(a, try pointerKey(a, root))).?;
        const store = state.service_blocks orelse return error.Invalid;
        var bytes: [4096]u8 = undefined;
        const digest = pointer[8..40].*;
        try store.get(store.context, digest, &bytes);
        if (!std.mem.eql(u8, &hash(&bytes), &digest)) return error.BadFormat;
        try w.writeAll(std.mem.trimEnd(u8, &bytes, "\x00"));
        return w.writeByte('}');
    }
    const table = try open(state, root, a);
    if (q.op == .readRows) {
        const current = if (table) |t| (try t.get(a, head_key)) orelse "0" else "0";
        try w.print("{{\"head\":\"{s}\",\"records\":{{", .{current});
        var rows = Rows{ .out = w };
        if (table) |t| {
            _ = try t.scan(.{ .keys = .{ .prefix = row_prefix } }, &rows, Rows.visit);
            try tables.read(t, w, rows.first);
        }
        try w.writeAll("}}");
        return;
    }
    if (q.op == .commitRows) return w.writeAll("true");
    if (q.op == .scan) {
        var scan = Scan{ .w = w, .query = q };
        try w.writeAll("{\"items\":[");
        const scan_prefix = if (q.prefix.len != 0) q.prefix else "\x00i";
        if (table) |t| _ = try t.scan(.{ .keys = .{ .prefix = scan_prefix } }, &scan, Scan.visit);
        return w.print("],\"total\":{d}}}", .{scan.total});
    }
    const t = table orelse return error.NotFound;
    if (q.op == .insert) {
        const rec = (try t.get(a, try receiptKey(a, q))) orelse return error.Conflict;
        const payload = try std.json.Stringify.valueAlloc(a, q, .{});
        if (rec.len != 40 or !std.mem.eql(u8, rec[8..], &hash(payload))) return error.Conflict;
    }
    try w.writeAll((try t.get(a, q.key)) orelse return error.NotFound);
}

test "service namespace excludes traversal and internal index keys" {
    var buf: [160]u8 = undefined;
    try std.testing.expectError(error.Invalid, scope(&buf, "a/b", "c"));
    try std.testing.expectError(error.Invalid, (Query{ .entity = "x", .key = "\x00i", .op = .get }).validate());
    try std.testing.expectError(error.Invalid, (Query{ .entity = "x", .prefix = "\x00r", .op = .scan }).validate());
    try (Query{ .entity = "records", .prefix = "abc", .op = .scan }).validate();
    try std.testing.expect(containsAsciiIgnoreCase("FIRST SECOND THIRD", "second"));
    try std.testing.expect(!containsAsciiIgnoreCase("FIRST SECOND", "third"));
    try std.testing.expectEqualStrings(prefix ++ "a/b", try scope(&buf, "a", "b"));
}

test "service records commit once per head across KV, row and column layouts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var state: kv.State = undefined;
    state.volume.allocator = a;
    state.store = db.Store.init(a);
    state.kv = try db.KV.create(&state.store, .{});
    for ([_][]const u8{ "kv", "tables", "columns" }) |name| {
        var path: [160]u8 = undefined;
        const root = try scope(&path, "example", name);
        var query = Query{ .entity = name, .op = .commitRows, .key = "0", .value = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"header\":{},\"r_hot_0\":{\"id\":\"a\",\"ts\":9,\"value\":2}}", .{}) };
        var bytes: [4096]u8 = undefined;
        const message = try packet(&bytes, root, query);
        try apply(&state, root, message[3 + root.len ..], 7);
        try apply(&state, root, message[3 + root.len ..], 8);
        try verifyCommit(&state, root, 7, a);
        try std.testing.expectError(error.Conflict, verifyCommit(&state, root, 8, a));
        var out = Writer.fixed(&bytes);
        try result(&state, root, .{ .entity = name, .op = .readRows }, a, &out);
        try std.testing.expect(std.mem.indexOf(u8, out.buffered(), "\"r_hot_0\":{\"id\":\"a\"") != null);
        query.key = "7";
        query.value = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"r_hot_0\":null}", .{});
        const deletion = try packet(&bytes, root, query);
        try apply(&state, root, deletion[3 + root.len ..], 9);
        out = Writer.fixed(&bytes);
        try result(&state, root, .{ .entity = name, .op = .readRows }, a, &out);
        try std.testing.expectEqualStrings("{\"head\":\"9\",\"records\":{\"header\":{}}}", out.buffered());
    }
}
