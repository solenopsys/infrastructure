const std = @import("std");

pub fn render(writer: *std.Io.Writer, items: []const std.json.Value) !void {
    for (items) |item| {
        try writer.writeAll("  • ");
        if (item == .string) {
            try writer.writeAll(item.string);
        } else if (item == .object) {
            const label = item.object.get("label") orelse .null;
            try writeScalar(writer, label);
            if (item.object.get("detail")) |detail| {
                try writer.writeAll("  ");
                try writeScalar(writer, detail);
            } else if (item.object.get("value")) |value| {
                try writer.writeAll(": ");
                try writeScalar(writer, value);
            }
        } else try writeScalar(writer, item);
        try writer.writeByte('\n');
    }
}

pub fn writeScalar(writer: *std.Io.Writer, value: std.json.Value) !void {
    switch (value) {
        .string => |text| try writer.writeAll(text),
        .integer => |number| try writer.print("{d}", .{number}),
        .float => |number| try writer.print("{d}", .{number}),
        .bool => |boolean| try writer.writeAll(if (boolean) "true" else "false"),
        .null => try writer.writeAll(""),
        else => {
            const encoded = try std.json.Stringify.valueAlloc(std.heap.page_allocator, value, .{});
            defer std.heap.page_allocator.free(encoded);
            try writer.writeAll(encoded);
        },
    }
}
