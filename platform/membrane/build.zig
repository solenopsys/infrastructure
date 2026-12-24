const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const revolution = b.dependency("revolution", .{});
    const behemoth = b.dependency("behemoth", .{ .target = target, .optimize = optimize });
    const expansion = b.dependency("expansion", .{ .target = target, .optimize = optimize });

    const membrane_mod = b.addModule("membrane", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = revolution.module("rutineset") },
            .{ .name = "behemoth", .module = behemoth.module("behemoth") },
            .{ .name = "expansion", .module = expansion.module("expansion") },
        },
    });

    const tests = b.addTest(.{
        .root_module = membrane_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const test_step = b.step("test", "Run Membrane gateway ring, admission, cache and RutineSet tests");
    test_step.dependOn(&run_tests.step);
}
