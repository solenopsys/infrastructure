//! One sharded KV root per (service, entity). The host supplies the service name.
const std = @import("std");
const db = @import("behemoth");
const kv = @import("replicated_kv.zig");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
pub const prefix = "\x00service/";
const Filter = struct { field: []const u8, equals: []const u8 = "", contains: []const u8 = "" };
const Op = enum { insert, get, scan };
pub const Query = struct {
    entity: []const u8,
    op: Op,
    key: []const u8 = "",
    prefix: []const u8 = "",
    operationId: []const u8 = "",
    value: std.json.Value = .null,
    filter: ?Filter = null,
    offset: u32 = 0,
    limit: u32 = 10,

    pub fn validate(q: Query) !void {
        if (!nameValid(q.entity)) return error.Invalid;
        if (q.op != .scan and (q.key.len == 0 or q.key.len > 128 or q.key[0] == 0)) return error.Invalid;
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
    const cmd: kv.Command = if (q.op == .insert) .insert_document else .get;
    buf[0] = @backingInt(cmd);
    std.mem.writeInt(u16, buf[1..3], @intCast(root.len), .little);
    var w = Writer.fixed(buf[3..]);
    try w.writeAll(root);
    if (q.op == .insert) try std.json.Stringify.value(q, .{}, &w);
    return buf[0 .. 3 + w.end];
}
fn open(state: *kv.State, root: []const u8, a: Allocator) !?db.KV {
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
pub fn apply(state: *kv.State, root: []const u8, payload: []const u8, op: u64) !void {
    var arena = std.heap.ArenaAllocator.init(state.volume.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const q = try std.json.parseFromSliceLeaky(Query, a, payload, .{});
    try q.validate();
    if (q.op != .insert or !std.mem.startsWith(u8, root, prefix)) return error.Invalid;
    var table = (try open(state, root, a)) orelse try db.KV.create(&state.store, .{ .shards = 2, .split_keys = &.{"m"} });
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
pub fn result(state: *kv.State, root: []const u8, q: Query, a: Allocator, w: *Writer) !void {
    const table = try open(state, root, a);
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
    try (Query{ .entity = "datasheets", .prefix = "STM32", .op = .scan }).validate();
    try std.testing.expect(containsAsciiIgnoreCase("CAP ALUM POLY 180UF", "poly"));
    try std.testing.expect(!containsAsciiIgnoreCase("CAP ALUM", "stm32"));
    try std.testing.expectEqualStrings(prefix ++ "a/b", try scope(&buf, "a", "b"));
}
