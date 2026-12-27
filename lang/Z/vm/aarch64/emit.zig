//! AAPCS64. Keep the arguments intact until the final move.
const Writer = @import("std").Io.Writer;
const I = @import("encoding.zig").Instruction;
const Op = @import("../ir.zig").Op;

fn put(w: *Writer, inst: I) !void {
    try w.writeInt(u32, @bitCast(inst), .little);
}

pub fn push(w: *Writer) !void {
    try put(w, .str(.x9, .{ .pre_index = .{ .base = .sp, .index = -16 } }));
}

pub fn load(w: *Writer, op: Op) !void {
    switch (op) {
        .first, .second => try put(w, .add(.x9, .xzr, .{ .register = if (op == .first) .x0 else .x1 })),
        .slot => |n| try put(w, .ldr(.x9, .{ .unsigned_offset = .{ .base = .sp, .offset = @as(u16, n) * 16 } })),
        .literal => |n| {
            try put(w, .movz(.x9, @truncate(n), .{}));
            inline for (1..4) |i| {
                const part: u16 = @truncate(n >> (i * 16));
                if (part != 0) try put(w, .movk(.x9, part, .{ .lsl = @fromBackingInt(@as(u2, i)) }));
            }
        },
        else => unreachable,
    }
}

pub fn combine(w: *Writer, op: Op) !void {
    try put(w, .ldr(.x10, .{ .post_index = .{ .base = .sp, .index = 16 } }));
    try put(w, switch (op) {
        .add_wrap => .add(.x9, .x10, .{ .register = .x9 }),
        .sub_wrap => .sub(.x9, .x10, .{ .register = .x9 }),
        .mul_wrap => .madd(.x9, .x10, .x9, .xzr),
        else => unreachable,
    });
}

pub fn drop(w: *Writer) !void {
    try put(w, .ldr(.x10, .{ .post_index = .{ .base = .sp, .index = 16 } }));
}

pub fn finish(w: *Writer) !void {
    try put(w, .add(.x0, .xzr, .{ .register = .x9 }));
    try put(w, .ret(.lr));
}
