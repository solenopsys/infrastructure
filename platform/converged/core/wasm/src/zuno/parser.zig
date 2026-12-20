const std = @import("std");

pub const ParsedClass = struct {
    raw: []const u8,
    base_class: []const u8,
    variants: []const []const u8,
    storage: []const []const u8,
    owns_storage: bool,

    pub fn deinit(self: *ParsedClass, allocator: std.mem.Allocator) void {
        if (self.owns_storage) {
            allocator.free(self.storage);
        }
    }
};

pub const ParseError = std.mem.Allocator.Error || error{
    InvalidSegment,
};

pub fn parse(allocator: std.mem.Allocator, raw: []const u8) ParseError!ParsedClass {
    if (raw.len == 0) return ParseError.InvalidSegment;

    const colon_idx = std.mem.indexOfScalar(u8, raw, ':');
    if (colon_idx == null) {
        return ParsedClass{
            .raw = raw,
            .base_class = raw,
            .variants = &[_][]const u8{},
            .storage = &[_][]const u8{},
            .owns_storage = false,
        };
    }

    var parts = std.ArrayList([]const u8).empty;
    defer parts.deinit(allocator);

    var iter = std.mem.splitScalar(u8, raw, ':');
    while (iter.next()) |segment| {
        if (segment.len == 0) return ParseError.InvalidSegment;
        try parts.append(allocator, segment);
    }

    if (parts.items.len < 2) return ParseError.InvalidSegment;

    const storage = try parts.toOwnedSlice(allocator);
    const base_slice = storage[storage.len - 1];
    return ParsedClass{
        .raw = raw,
        .base_class = base_slice,
        .variants = storage[0 .. storage.len - 1],
        .storage = storage,
        .owns_storage = true,
    };
}

const testing = std.testing;

test "parser handles base class only" {
    var parsed = try parse(testing.allocator, "flex");
    defer parsed.deinit(testing.allocator);
    try testing.expectEqualStrings("flex", parsed.base_class);
    try testing.expectEqual(@as(usize, 0), parsed.variants.len);
}

test "parser splits chain" {
    var parsed = try parse(testing.allocator, "md:hover:text-red");
    defer parsed.deinit(testing.allocator);
    try testing.expectEqualStrings("text-red", parsed.base_class);
    try testing.expectEqual(@as(usize, 2), parsed.variants.len);
    try testing.expectEqualStrings("md", parsed.variants[0]);
    try testing.expectEqualStrings("hover", parsed.variants[1]);
}

test "parser rejects empty segments" {
    try testing.expectError(ParseError.InvalidSegment, parse(testing.allocator, "hover::bg"));
}
