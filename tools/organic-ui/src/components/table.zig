const std = @import("std");
const list = @import("list.zig");

pub fn render(writer: *std.Io.Writer, columns: []const std.json.Value, rows: []const std.json.Value) !void {
    const widths = try std.heap.page_allocator.alloc(usize, columns.len);
    defer std.heap.page_allocator.free(widths);
    for (columns, 0..) |column, index| widths[index] = cellWidth(column);
    for (rows) |row| {
        if (row != .array) continue;
        for (columns, 0..) |_, index| {
            if (index < row.array.items.len) widths[index] = @max(widths[index], cellWidth(row.array.items[index]));
        }
    }

    for (columns, 0..) |column, index| {
        if (index != 0) try writer.writeAll("  ");
        try list.writeScalar(writer, column);
        try pad(writer, widths[index] - cellWidth(column));
    }
    try writer.writeByte('\n');
    for (columns, 0..) |_, index| {
        if (index != 0) try writer.writeAll("  ");
        for (0..widths[index]) |_| try writer.writeByte('-');
    }
    try writer.writeByte('\n');
    for (rows) |row| {
        if (row != .array) continue;
        for (columns, 0..) |_, index| {
            if (index != 0) try writer.writeAll("  ");
            if (index < row.array.items.len) {
                const value = row.array.items[index];
                try list.writeScalar(writer, value);
                try pad(writer, widths[index] - cellWidth(value));
            }
        }
        try writer.writeByte('\n');
    }
}

fn cellWidth(value: std.json.Value) usize {
    return switch (value) {
        .string => |text| text.len,
        .integer => |number| std.fmt.count("{d}", .{number}),
        .float => |number| std.fmt.count("{d}", .{number}),
        .bool => |boolean| if (boolean) 4 else 5,
        else => 0,
    };
}

fn pad(writer: *std.Io.Writer, count: usize) !void {
    for (0..count) |_| try writer.writeByte(' ');
}
