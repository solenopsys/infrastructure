const std = @import("std");

const Error = @import("../errors.zig").Error;

pub const Bytes = std.ArrayList(u8);

pub fn write(comptime T: type, bytes: []u8, value: T) void {
    std.mem.writeInt(T, bytes[0..@sizeOf(T)], value, .little);
}

pub fn append(comptime T: type, bytes: *Bytes, allocator: std.mem.Allocator, value: T) Error!void {
    write(T, try bytes.addManyAsSlice(allocator, @sizeOf(T)), value);
}

pub const Reader = struct {
    remaining: []const u8,

    pub fn take(self: *Reader, len: usize) Error![]const u8 {
        if (len > self.remaining.len) return error.BadFormat;
        const bytes = self.remaining[0..len];
        self.remaining = self.remaining[len..];
        return bytes;
    }

    pub fn int(self: *Reader, comptime T: type) Error!T {
        const bytes = try self.take(@sizeOf(T));
        return std.mem.readInt(T, bytes[0..@sizeOf(T)], .little);
    }

    pub fn done(self: Reader) Error!void {
        if (self.remaining.len != 0) return error.BadFormat;
    }
};

pub fn read(comptime T: type, bytes: []const u8) Error!T {
    var reader: Reader = .{ .remaining = bytes };
    return reader.int(T);
}

pub fn length(value: usize) Error!u32 {
    return std.math.cast(u32, value) orelse error.BlockTooLarge;
}

pub fn tag(comptime T: type, value: u8) Error!T {
    inline for (@typeInfo(T).@"enum".field_values) |tag_value| {
        if (value == tag_value) return @fromBackingInt(@intCast(value));
    }
    return error.BadFormat;
}

test "truncated reads leave the cursor untouched and trailing bytes are rejected" {
    var r = Reader{ .remaining = "\x01\x02" };
    try std.testing.expectError(error.BadFormat, r.int(u32));
    try std.testing.expectError(error.BadFormat, r.done());
    try std.testing.expectEqual(513, try r.int(u16));
    try r.done();
}
