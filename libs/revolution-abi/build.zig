const std = @import("std");

pub fn build(b: *std.Build) void {
    _ = b.addModule("revolution-abi", .{ .root_source_file = b.path("root.zig") });
}
