//! Dedicated KV entity for expiring values. The caller supplies the clock
//! (Unix milliseconds) so replay and recovery use the exact same time.
const std = @import("std");
const KV = @import("kv.zig").KV;
const Error = @import("../errors.zig").Error;
const format = @import("../storage/format.zig");
const Allocator = std.mem.Allocator;
const catalog = @import("../catalog/catalog.zig");

const magic = "BHT1";
const header = magic.len + 8;
fn expiry(raw: []const u8) Error!u64 {
    if (raw.len < header or !std.mem.startsWith(u8, raw, magic)) return error.BadFormat;
    return format.read(u64, raw[magic.len..]);
}

pub fn put(kv: *KV, key: []const u8, value: []const u8, expires_at: u64) Error!void {
    const a = kv.store.allocator;
    const data = try a.alloc(u8, std.math.add(usize, header, value.len) catch return error.InvalidValue);
    defer a.free(data);
    @memcpy(data[0..magic.len], magic);
    format.write(u64, data[magic.len..], expires_at);
    @memcpy(data[header..], value);
    try kv.put(key, data);
}

/// The returned bytes belong to the caller. Empty values remain distinguishable from misses.
pub fn get(kv: KV, a: Allocator, key: []const u8, now: u64) Error!?[]u8 {
    const raw = (try kv.get(a, key)) orelse return null;
    defer a.free(raw);
    if (try expiry(raw) <= now) return null;
    return try a.dupe(u8, raw[header..]);
}

/// Only return the secret after successful catalog publication.
pub fn consume(cat: *catalog.Catalog, scope: catalog.Scope, name: []const u8, a: Allocator, key: []const u8, now: u64) Error!?[]u8 {
    var tx = try cat.begin(scope);
    defer tx.deinit();
    var kv = try tx.kv(name);
    const value = try get(kv, a, key, now) orelse return null;
    errdefer a.free(value);
    if (!try kv.delete(key)) return error.Conflict;
    try tx.stageKV(name, kv);
    _ = try tx.commit();
    return value;
}

/// Bound the number of staged removals. An invalid record aborts this batch.
pub fn purge(kv: *KV, selection: KV.Selection, now: u64, max_deletes: usize) Error!usize {
    if (max_deletes == 0) return 0;
    const Sweep = struct {
        temp: Allocator,
        now: u64,
        limit: usize,
        changes: std.ArrayList(KV.Change) = .empty,
        fn visit(ptr: ?*anyopaque, _: KV.Route, key: []const u8, value: []const u8) Error!bool {
            const self: *@This() = @ptrCast(@alignCast(ptr.?));
            if (try expiry(value) <= self.now) try self.changes.append(self.temp, .{ .key = try self.temp.dupe(u8, key), .value = null });
            return self.changes.items.len < self.limit;
        }
    };
    var arena = std.heap.ArenaAllocator.init(kv.store.allocator);
    defer arena.deinit();
    var sweep = Sweep{ .temp = arena.allocator(), .now = now, .limit = max_deletes };
    _ = try kv.scan(.{ .keys = selection }, &sweep, Sweep.visit);
    try kv.applyBatch(sweep.changes.items);
    return sweep.changes.items.len;
}

test "expiry rejects truncated or unrelated values" {
    try std.testing.expectError(error.BadFormat, expiry("BHT1"));
    try std.testing.expectError(error.BadFormat, expiry("not a timestamp"));
}
