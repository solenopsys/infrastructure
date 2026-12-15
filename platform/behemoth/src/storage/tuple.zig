const std = @import("std");
const format = @import("format.zig");
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;

const Tag = enum(u8) { null_value = 0, boolean = 1, signed, unsigned, text, bytes, float };

pub const Part = union(Tag) {
    null_value,
    boolean: bool,
    signed: i64,
    unsigned: u64,
    text: []const u8,
    bytes: []const u8,
    float: f64,
};

pub fn encode(allocator: Allocator, fields: []const Part) Error![]u8 {
    var bytes: format.Bytes = .empty;
    defer bytes.deinit(allocator);
    try append(&bytes, allocator, fields);
    return bytes.toOwnedSlice(allocator);
}

/// Each field is terminated or fixed-width, so a tuple of complete fields
/// can also be searched as a prefix. Integer and string keys preserve order.
pub fn append(bytes: *format.Bytes, allocator: Allocator, fields: []const Part) Error!void {
    for (fields) |field| {
        try appendPart(bytes, allocator, field, false);
    }
}

pub fn appendPart(bytes: *format.Bytes, allocator: Allocator, field: Part, descending: bool) Error!void {
    const start = bytes.items.len;
    const sign = @as(u64, 1) << 63;
    try bytes.append(allocator, @backingInt(@as(Tag, field)));
    switch (field) {
        .null_value => {},
        .boolean => |flag| try bytes.append(allocator, @intFromBool(flag)),
        .signed => |value| try appendNumber(bytes, allocator, @as(u64, @bitCast(value)) ^ sign),
        .unsigned => |value| try appendNumber(bytes, allocator, value),
        .float => |value| {
            if (std.math.isNan(value)) return error.InvalidValue;
            const bits: u64 = if (value == 0) 0 else @bitCast(value);
            try appendNumber(bytes, allocator, if (bits & sign != 0) ~bits else bits ^ sign);
        },
        .text => |value| try appendString(bytes, allocator, value),
        .bytes => |value| try appendString(bytes, allocator, value),
    }
    if (descending) for (bytes.items[start..]) |*byte| {
        byte.* = ~byte.*;
    };
}

pub fn fromValue(value: @import("../entities/schema.zig").Value) Part {
    return switch (value) {
        .null_value => .null_value,
        .boolean => |v| .{ .boolean = v },
        .int => |v| .{ .signed = v },
        .uint => |v| .{ .unsigned = v },
        .float => |v| .{ .float = v },
        .text => |v| .{ .text = v },
        .bytes => |v| .{ .bytes = v },
    };
}

fn appendNumber(bytes: *format.Bytes, allocator: Allocator, number: u64) Error!void {
    const out = try bytes.addManyAsSlice(allocator, 8);
    std.mem.writeInt(u64, out[0..8], number, .big);
}

fn appendString(bytes: *format.Bytes, allocator: Allocator, value: []const u8) Error!void {
    var rest = value;
    while (std.mem.indexOfScalar(u8, rest, 0)) |zero| {
        try bytes.appendSlice(allocator, rest[0..zero]);
        try bytes.appendSlice(allocator, &.{ 0, 0xff });
        rest = rest[zero + 1 ..];
    }
    try bytes.appendSlice(allocator, rest);
    try bytes.appendSlice(allocator, &.{ 0, 0 });
}

test "descending tuple encoding reverses signed order" {
    const t = std.testing;
    var a: format.Bytes = .empty;
    defer a.deinit(t.allocator);
    var b: format.Bytes = .empty;
    defer b.deinit(t.allocator);
    try appendPart(&a, t.allocator, .{ .signed = -1 }, true);
    try appendPart(&b, t.allocator, .{ .signed = 0 }, true);
    try t.expectEqual(.gt, std.mem.order(u8, a.items, b.items));
}
