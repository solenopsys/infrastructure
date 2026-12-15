//! Optional column-manifest trailer. Signed integers are biased so that the
//! same comparisons work for timestamps before epoch and unsigned counters.
const std = @import("std");
const format = @import("../storage/format.zig");
const Value = @import("schema.zig").Value;
const Error = @import("../errors.zig").Error;
pub const magic = "BHZ1";
pub const width = 17;
pub const Bounds = struct {
    min: u64,
    max: u64,
    pub fn key(v: Value) ?u64 {
        return switch (v) {
            .int => |x| @as(u64, @bitCast(x)) ^ (@as(u64, 1) << 63),
            .uint => |x| x,
            else => null,
        };
    }
    pub fn encode(out: []u8, values: []const Value) void {
        var lo: u64 = std.math.maxInt(u64);
        var hi: u64 = 0;
        @memset(out, 0);
        for (values) |v| {
            if (v == .null_value) continue;
            const k = key(v) orelse return;
            lo = @min(lo, k);
            hi = @max(hi, k);
        }
        if (lo > hi) return;
        out[0] = 1;
        format.write(u64, out[1..], lo);
        format.write(u64, out[9..], hi);
    }
    pub fn decode(raw: []const u8) Error!?Bounds {
        if (raw.len != width) return error.BadFormat;
        if (raw[0] == 0) return null;
        const lo = try format.read(u64, raw[1..]);
        const hi = try format.read(u64, raw[9..]);
        if (raw[0] != 1 or lo > hi) return error.BadFormat;
        return .{ .min = lo, .max = hi };
    }
};
test "bounds ignore NULL, preserve signed order, reject reversed metadata" {
    const t = std.testing;
    var buf: [width]u8 = undefined;
    Bounds.encode(&buf, &.{ .null_value, .{ .int = 2 }, .{ .int = -3 } });
    const zone = (try Bounds.decode(&buf)).?;
    try t.expectEqual(Bounds.key(.{ .int = -3 }).?, zone.min);
    try t.expect(zone.max > zone.min);
    format.write(u64, buf[9..], 0);
    try t.expectError(error.BadFormat, Bounds.decode(&buf));
    Bounds.encode(&buf, &.{.null_value});
    try t.expect(try Bounds.decode(&buf) == null);
    Bounds.encode(&buf, &.{.{ .uint = std.math.maxInt(u64) }});
    try t.expectEqual(std.math.maxInt(u64), (try Bounds.decode(&buf)).?.min);
}
