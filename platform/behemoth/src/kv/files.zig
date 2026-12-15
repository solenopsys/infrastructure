//! One KV snapshot contains ordered manifests, immutable chunks and reference
//! counters. File operations stage all changes before swapping the KV handle.
const std = @import("std");
const KV = @import("kv.zig").KV;
const Hash = @import("../storage/blocks.zig").Hash;
const format = @import("../storage/format.zig");
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;
const stride = @sizeOf(Hash);

fn digest(bytes: []const u8) Hash {
    var result: Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    return result;
}

fn manifestKey(a: Allocator, name: []const u8) Error![]u8 {
    if (name.len == 0) return error.InvalidName;
    return std.mem.concat(a, u8, &.{ "f", name });
}

fn adjust(kv: *KV, hash: Hash, bytes: ?[]const u8) Error!void {
    const a = kv.store.allocator;
    const counter = "r".* ++ hash;
    const key = "c".* ++ hash;
    const raw = try kv.get(a, &counter);
    defer if (raw) |v| a.free(v);
    var refs: u64 = 0;
    if (raw) |v| {
        if (v.len != 8) return error.BadFormat;
        refs = try format.read(u64, v);
        if (refs == 0) return error.BadFormat;
    }
    if (bytes) |payload| {
        if (refs == 0) try kv.put(&key, payload);
        refs = std.math.add(u64, refs, 1) catch return error.InvalidValue;
    } else {
        if (refs == 0) return error.BadFormat;
        refs -= 1;
        if (refs == 0) {
            try kv.applyBatch(&.{ .{ .key = &key, .value = null }, .{ .key = &counter, .value = null } });
            return;
        }
    }
    var encoded: [8]u8 = undefined;
    format.write(u64, &encoded, refs);
    try kv.put(&counter, &encoded);
}

fn detach(kv: *KV, key: []const u8) Error!bool {
    const a = kv.store.allocator;
    const raw = try kv.get(a, key) orelse return false;
    defer a.free(raw);
    if (raw.len % stride != 0) return error.BadFormat;
    var i: usize = 0;
    while (i < raw.len) : (i += stride) try adjust(kv, raw[i..][0..stride].*, null);
    return kv.delete(key);
}

pub fn remove(kv: *KV, name: []const u8) Error!bool {
    const a = kv.store.allocator;
    const key = try manifestKey(a, name);
    defer a.free(key);
    var next = kv.*;
    if (!try detach(&next, key)) return false;
    kv.* = next;
    return true;
}

pub fn replace(kv: *KV, name: []const u8, chunks: []const []const u8) Error!void {
    const a = kv.store.allocator;
    const key = try manifestKey(a, name);
    defer a.free(key);
    var next = kv.*;
    _ = try detach(&next, key);
    const hashes = try a.alloc(Hash, chunks.len);
    defer a.free(hashes);
    for (chunks, hashes) |chunk, *hash| {
        hash.* = digest(chunk);
        try adjust(&next, hash.*, chunk);
    }
    try next.put(key, std.mem.sliceAsBytes(hashes));
    kv.* = next;
}

/// Payloads are borrowed only until the callback returns.
pub fn read(kv: KV, name: []const u8, ctx: ?*anyopaque, visit: *const fn (?*anyopaque, []const u8) Error!void) Error!void {
    const a = kv.store.allocator;
    const key = try manifestKey(a, name);
    defer a.free(key);
    const raw = try kv.get(a, key) orelse return error.MissingEntity;
    defer a.free(raw);
    if (raw.len % stride != 0) return error.BadFormat;
    var i: usize = 0;
    while (i < raw.len) : (i += stride) {
        const hash = raw[i..][0..stride].*;
        const data = try kv.get(a, &("c".* ++ hash)) orelse return error.MissingBlock;
        defer a.free(data);
        if (!std.mem.eql(u8, &hash, &digest(data))) return error.BadFormat;
        try visit(ctx, data);
    }
}

test "failed removal of malformed manifest retains original snapshot" {
    const t = std.testing;
    var store = @import("../storage/blocks.zig").Store.init(t.allocator);
    defer store.deinit();
    var kv = try KV.create(&store, .{});
    try kv.put("fname", "broken");
    const root = kv.snapshot;
    try t.expectError(error.BadFormat, remove(&kv, "name"));
    try t.expectEqual(root, kv.snapshot);
    try t.expectError(error.InvalidName, replace(&kv, "", &.{}));
}
