const std = @import("std");
const List = @import("components/list.zig");
const ProgressBar = @import("components/progress_bar.zig");
const Table = @import("components/table.zig");

extern "c" fn write(fd: c_int, buffer: [*]const u8, count: usize) isize;
extern "c" fn isatty(fd: c_int) c_int;

var progress_line_open = false;
var spinner_index: usize = 0;
var last_noninteractive_progress: ?u64 = null;
const spinner_frames = "|/-\\";

pub fn call(request_json: []const u8) ![]const u8 {
    const allocator = std.heap.page_allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parsed = try std.json.parseFromSlice(std.json.Value, a, request_json, .{});
    const request = parsed.value;
    if (!isStringField(request, "plugin", "cli-ui")) return error.InvalidPluginName;
    const method = stringField(request, "method") orelse return error.MissingMethod;
    if (!std.mem.eql(u8, method, "render")) return error.UnknownMethod;
    const payload = objectField(request, "payload") orelse return error.MissingPayload;
    const model = objectField(payload, "model") orelse return error.MissingModel;
    const is_progress = stringField(model, "view") != null and std.mem.eql(u8, stringField(model, "view").?, "progress");
    if (progress_line_open and !is_progress) {
        try writeAll("\n");
        progress_line_open = false;
    }
    const interactive_progress = is_progress and isatty(1) != 0;
    if (interactive_progress) try writeAll("\r");
    var output: std.Io.Writer.Allocating = .init(a);
    try render(&output.writer, model, interactive_progress);
    if (is_progress and !interactive_progress) {
        const hash = std.hash.Fnv1a_64.hash(output.written());
        if (last_noninteractive_progress == hash) {
            return "null";
        }
        last_noninteractive_progress = hash;
    } else if (!is_progress) last_noninteractive_progress = null;
    try writeAll(output.written());
    progress_line_open = interactive_progress;
    if (progress_line_open) try writeAll("\x1b[K");
    return "null";
}

fn render(writer: *std.Io.Writer, model: std.json.Value, interactive_progress: bool) !void {
    const view = stringField(model, "view") orelse "json";
    if (std.mem.eql(u8, view, "text")) {
        const text = stringField(model, "text") orelse return error.MissingText;
        try writer.writeAll(text);
        try writer.writeByte('\n');
    } else if (std.mem.eql(u8, view, "list")) {
        try writeTitle(writer, model);
        if (arrayField(model, "items")) |items| try List.render(writer, items);
    } else if (std.mem.eql(u8, view, "progress")) {
        const current = integerField(model, "current") orelse 0;
        const total = integerField(model, "total") orelse 0;
        if (!interactive_progress) try writeTitle(writer, model);
        try ProgressBar.render(writer, current, total, 24);
        if (interactive_progress) {
            try writer.print("  {c}", .{spinner_frames[spinner_index]});
            spinner_index = (spinner_index + 1) % spinner_frames.len;
            if (stringField(model, "title")) |title| try writer.print("  {s}", .{title});
            if (stringField(model, "detail")) |detail| try writer.print("  {s}", .{detail});
        } else {
            if (stringField(model, "detail")) |detail| try writer.print("  {s}", .{detail});
            try writer.writeByte('\n');
        }
    } else if (std.mem.eql(u8, view, "table")) {
        try writeTitle(writer, model);
        const columns = arrayField(model, "columns") orelse return error.MissingColumns;
        const rows = arrayField(model, "rows") orelse return error.MissingRows;
        try Table.render(writer, columns, rows);
    } else if (std.mem.eql(u8, view, "summary")) {
        try writeTitle(writer, model);
        if (arrayField(model, "fields")) |fields| try List.render(writer, fields);
    } else {
        const value = objectField(model, "value") orelse model;
        const encoded = try std.json.Stringify.valueAlloc(std.heap.page_allocator, value, .{ .whitespace = .indent_2 });
        defer std.heap.page_allocator.free(encoded);
        try writer.writeAll(encoded);
        try writer.writeByte('\n');
    }
}

fn writeTitle(writer: *std.Io.Writer, model: std.json.Value) !void {
    if (stringField(model, "title")) |title| try writer.print("{s}\n", .{title});
}

fn writeAll(bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const count = write(1, bytes.ptr + offset, bytes.len - offset);
        if (count <= 0) return error.StdoutWriteFailed;
        offset += @intCast(count);
    }
}

fn objectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    return switch (value) {
        .object => |object| object.get(key),
        else => null,
    };
}
fn arrayField(value: std.json.Value, key: []const u8) ?[]const std.json.Value {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .array => |array| array.items,
        else => null,
    };
}
fn stringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .string => |text| text,
        else => null,
    };
}
fn integerField(value: std.json.Value, key: []const u8) ?u64 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .integer => |number| if (number >= 0) @intCast(number) else null,
        else => null,
    };
}
fn isStringField(value: std.json.Value, key: []const u8, expected: []const u8) bool {
    const actual = stringField(value, key) orelse return false;
    return std.mem.eql(u8, actual, expected);
}

test "summary and list views render structured fields" {
    const allocator = std.testing.allocator;
    const json = "{\"view\":\"summary\",\"title\":\"Complete\",\"fields\":[{\"label\":\"Blocks\",\"value\":3}]}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    try render(&output.writer, parsed.value, false);
    try std.testing.expectEqualStrings("Complete\n  • Blocks: 3\n", output.written());
}

test "progress view clamps completed progress to one hundred percent" {
    const allocator = std.testing.allocator;
    const json = "{\"view\":\"progress\",\"current\":120,\"total\":100}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    try render(&output.writer, parsed.value, false);
    try std.testing.expect(std.mem.endsWith(u8, output.written(), "100%\n"));
}

test "table view aligns values and renders rows" {
    const allocator = std.testing.allocator;
    const json = "{\"view\":\"table\",\"columns\":[\"Name\",\"Count\"],\"rows\":[[\"blocks\",12]]}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    try render(&output.writer, parsed.value, false);
    try std.testing.expectEqualStrings("Name    Count\n------  -----\nblocks  12   \n", output.written());
}

test "interactive progress keeps the bar at the start of the line" {
    const allocator = std.testing.allocator;
    const json = "{\"view\":\"progress\",\"title\":\"Pulling alpine · layer 1/1\",\"current\":50,\"total\":100,\"detail\":\"1 MiB / 2 MiB\"}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    try render(&output.writer, parsed.value, true);
    try std.testing.expect(std.mem.startsWith(u8, output.written(), "[============            ] 50%"));
    try std.testing.expect(std.mem.indexOf(u8, output.written(), "Pulling alpine") != null);
}
