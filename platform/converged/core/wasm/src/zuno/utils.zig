const std = @import("std");

pub fn escapeClass(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var new_len: usize = 0;
    for (raw) |c| {
        if (c == ':') {
            new_len += 2;
        } else {
            new_len += 1;
        }
    }

    const buffer = try allocator.alloc(u8, new_len);
    var i: usize = 0;
    for (raw) |c| {
        if (c == ':') {
            buffer[i] = '\\';
            buffer[i + 1] = ':';
            i += 2;
        } else {
            buffer[i] = c;
            i += 1;
        }
    }
    return buffer;
}

pub fn joinWithColon(allocator: std.mem.Allocator, parts: []const []const u8) ![]u8 {
    if (parts.len == 0) {
        return allocator.alloc(u8, 0);
    }

    var total: usize = parts.len - 1; // for ':' separators
    for (parts) |segment| {
        total += segment.len;
    }

    const buffer = try allocator.alloc(u8, total);
    var index: usize = 0;
    for (parts, 0..) |segment, i| {
        if (i != 0) {
            buffer[index] = ':';
            index += 1;
        }
        std.mem.copyForwards(u8, buffer[index .. index + segment.len], segment);
        index += segment.len;
    }

    return buffer;
}

pub fn duplicate(allocator: std.mem.Allocator, value: []const u8) ![]u8 {
    return try allocator.dupe(u8, value);
}

const testing = std.testing;

test "escapeClass adds backslashes before colons" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const result = try escapeClass(alloc, "md:hover:bg-red");
    defer alloc.free(result);

    try testing.expectEqualStrings("md\\:hover\\:bg-red", result);
}

test "joinWithColon concatenates parts" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const parts = [_][]const u8{"md", "hover", "focus"};
    const result = try joinWithColon(alloc, &parts);
    defer alloc.free(result);

    try testing.expectEqualStrings("md:hover:focus", result);
}
