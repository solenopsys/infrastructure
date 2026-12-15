const std = @import("std");
const format = @import("../storage/format.zig");
const tuple = @import("../storage/tuple.zig");
const KV = @import("../kv/kv.zig").KV;
const Error = @import("../errors.zig").Error;

pub const Mode = enum { unique, non_unique };

/// Index keys use the same byte ordering as KV. A non-unique index adds the
/// primary key as a final field so duplicate indexed values stay adjacent.
pub fn key(allocator: std.mem.Allocator, mode: Mode, fields: []const tuple.Part, primary_key: []const u8) Error![]u8 {
    var encoded: format.Bytes = .empty;
    defer encoded.deinit(allocator);
    try tuple.append(&encoded, allocator, fields);
    if (mode == .non_unique) try tuple.append(&encoded, allocator, &.{.{ .bytes = primary_key }});
    return encoded.toOwnedSlice(allocator);
}

/// Updates a unique index snapshot. The caller stages the returned KV handle
/// together with its primary entity in the catalog transaction.
pub fn putUnique(index: *KV, allocator: std.mem.Allocator, fields: []const tuple.Part, primary_key: []const u8) Error!void {
    const encoded = try key(allocator, .unique, fields, primary_key);
    defer allocator.free(encoded);
    if (try index.get(allocator, encoded)) |existing| {
        defer allocator.free(existing);
        if (!std.mem.eql(u8, existing, primary_key)) return error.UniqueViolation;
        return;
    }
    try index.put(encoded, primary_key);
}

test "nonunique suffix keeps identical fields adjacent and separates primary keys" {
    const t = std.testing;
    const fields = [_]tuple.Part{.{ .text = "a\x00b" }};
    const prefix = try key(t.allocator, .unique, &fields, "1");
    defer t.allocator.free(prefix);
    const first = try key(t.allocator, .non_unique, &fields, "1");
    defer t.allocator.free(first);
    const second = try key(t.allocator, .non_unique, &fields, "2");
    defer t.allocator.free(second);
    try t.expect(std.mem.startsWith(u8, first, prefix));
    try t.expect(std.mem.startsWith(u8, second, prefix));
    try t.expectEqual(.lt, std.mem.order(u8, first, second));
}
