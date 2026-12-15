//! Typed old/incoming field policies for conflict updates.
const std = @import("std");
const schema = @import("../entities/schema.zig");
const records = @import("../query/records.zig");
const Error = @import("../errors.zig").Error;
const Value = schema.Value;
pub const Rule = struct {
    field: u32,
    operation: union(enum) { replace, keep_nonblank, min, max, add, prefer: []const []const u8 },

    fn rank(list: []const []const u8, text: []const u8) usize {
        for (list, 0..) |item, i| if (std.mem.eql(u8, item, text)) return i;
        return list.len;
    }
    pub fn evaluate(self: Rule, old: Value, new: Value) Error!Value {
        if (self.operation == .replace) return new;
        if (new == .null_value) return old;
        if (old != .null_value and std.meta.activeTag(old) != std.meta.activeTag(new)) return error.InvalidValue;
        switch (self.operation) {
            .replace => unreachable,
            .keep_nonblank => return if (new != .text) error.InvalidQuery else if (new.text.len == 0) old else new,
            .prefer => |list| {
                if (new != .text) return error.InvalidQuery;
                return if (old == .null_value or rank(list, new.text) < rank(list, old.text)) new else old;
            },
            .min, .max => {
                if (old == .null_value) return new;
                const order = records.compare(old, new, .binary);
                return if ((self.operation == .min and order == .gt) or (self.operation == .max and order == .lt)) new else old;
            },
            .add => return switch (new) {
                .int => |v| .{ .int = std.math.add(i64, if (old == .null_value) 0 else old.int, v) catch return error.InvalidValue },
                .uint => |v| .{ .uint = std.math.add(u64, if (old == .null_value) 0 else old.uint, v) catch return error.InvalidValue },
                .float => |v| blk: {
                    const result = v + if (old == .null_value) 0 else old.float;
                    if (!std.math.isFinite(result)) return error.InvalidValue;
                    break :blk .{ .float = result };
                },
                else => error.InvalidQuery,
            },
        }
    }
};

test "merge policies preserve values on null and reject overflowing counters" {
    const t = std.testing;
    const add = Rule{ .field = 1, .operation = .add };
    try t.expectEqual(5, (try add.evaluate(.{ .int = 5 }, .null_value)).int);
    try t.expectError(error.InvalidValue, add.evaluate(.{ .uint = std.math.maxInt(u64) }, .{ .uint = 1 }));
    try t.expectError(error.InvalidQuery, add.evaluate(.null_value, .{ .text = "x" }));
    try t.expectEqual(3, (try add.evaluate(.{ .int = 1 }, .{ .int = 2 })).int);
}
