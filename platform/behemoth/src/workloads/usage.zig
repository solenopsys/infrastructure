const db = @import("../root.zig");
pub const usage = db.Report{ .nodes = &.{
    .{ .scan = .{ .name = "links" } },
    .{ .scan = .{ .name = "events", .where = &.{
        .{ .field = 3, .op = .ge, .value = .{ .int = 10 } },
        .{ .field = 3, .op = .le, .value = .{ .int = 20 } },
    } } },
    .{ .join = .{ .left = 0, .right = 1, .kind = .left, .left_fields = &.{2}, .right_index = "func", .fields = &.{
        .{ .id = 1, .source = .{ .left = 1 } },
        .{ .id = 2, .source = .{ .right = 1 } },
        .{ .id = 3, .source = .{ .right = 2 } },
        .{ .id = 4, .source = .{ .right = 3 } },
    } } },
    .{ .aggregate = .{ .input = 2, .query = .{
        .by = &.{.{ .column = .{ .field = 1 } }},
        .measures = &.{
            .{ .operation = .count, .column = .{ .field = 2 } },
            .{ .operation = .count_distinct, .column = .{ .field = 3 } },
            .{ .operation = .max, .column = .{ .field = 4 } },
        },
        .order_by = &.{.{ .target = .{ .measure = 0 }, .direction = .desc }},
    } } },
} };
