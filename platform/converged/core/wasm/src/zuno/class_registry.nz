const std = @import("std");

const ColorEntry = struct {
    name: []const u8,
    value: []const u8,
};

const colors = [_]ColorEntry{
    .{ .name = "bg-blue-600", .value = "#2563eb" },
    .{ .name = "bg-red", .value = "#ef4444" },
    .{ .name = "text-black", .value = "#000000" },
    .{ .name = "text-blue", .value = "#2563eb" },
};

fn spacingValue(buf: []u8, raw: []const u8) ?[]const u8 {
    const value = std.fmt.parseUnsigned(u32, raw, 10) catch return null;
    const whole = value / 4;
    const rem = value % 4;
    const rem_suffix = switch (rem) {
        0 => "",
        1 => ".25",
        2 => ".5",
        3 => ".75",
        else => "",
    };
    const written = std.fmt.bufPrint(buf, "{d}{s}rem", .{ whole, rem_suffix }) catch return null;
    return written;
}

fn spacingRule(
    allocator: std.mem.Allocator,
    class_name: []const u8,
    prefix: []const u8,
    prop_a: []const u8,
    prop_b: []const u8,
) !?[]u8 {
    if (!std.mem.startsWith(u8, class_name, prefix)) return null;
    const raw_value = class_name[prefix.len..];
    var rem_buf: [16]u8 = undefined;
    const rem = spacingValue(rem_buf[0..], raw_value) orelse return null;
    return try std.fmt.allocPrint(
        allocator,
        ".{s} {{ {s}: {s}; {s}: {s}; }}",
        .{ class_name, prop_a, rem, prop_b, rem },
    );
}

fn roundedRule(allocator: std.mem.Allocator, class_name: []const u8) !?[]u8 {
    if (!std.mem.eql(u8, class_name, "rounded")) return null;
    return try std.fmt.allocPrint(allocator, ".{s} {{ border-radius: 0.25rem; }}", .{class_name});
}

fn colorRule(allocator: std.mem.Allocator, class_name: []const u8) !?[]u8 {
    for (colors) |entry| {
        if (std.mem.eql(u8, entry.name, class_name)) {
            const property = if (std.mem.startsWith(u8, class_name, "bg-")) "background-color" else "color";
            return try std.fmt.allocPrint(allocator, ".{s} {{ {s}: {s}; }}", .{ class_name, property, entry.value });
        }
    }
    return null;
}

pub fn generate(allocator: std.mem.Allocator, name: []const u8) !?[]u8 {
    if (try spacingRule(allocator, name, "px-", "padding-left", "padding-right")) |css| return css;
    if (try spacingRule(allocator, name, "py-", "padding-top", "padding-bottom")) |css| return css;
    if (try colorRule(allocator, name)) |css| return css;
    if (try roundedRule(allocator, name)) |css| return css;
    return null;
}
