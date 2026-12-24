const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const revolution = b.dependency("revolution", .{});

    const expansion_mod = b.addModule("expansion", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "behemoth", .module = b.dependency("behemoth", .{ .target = target, .optimize = optimize }).module("behemoth") },
            .{ .name = "rutineset", .module = revolution.module("rutineset") },
        },
    });

    const tests = b.addTest(.{
        .root_module = expansion_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const test_step = b.step("test", "Run Expansion distributed storage and network orchestration tests");
    test_step.dependOn(&run_tests.step);
}
