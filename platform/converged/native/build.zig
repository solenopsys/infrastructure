const std = @import("std");

pub fn build(b: *std.Build) void {
    const zrun_sources = b.dependency("zrun", .{}).namedLazyPath("sources");
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const revolution = b.dependency("revolution", .{});
    const zrun_mod = b.createModule(.{
        .root_source_file = zrun_sources.path(b, "src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const native_mod = b.addModule("converged-native", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = revolution.module("rutineset") },
            .{ .name = "zrun", .module = zrun_mod },
        },
    });

    const lib_mod = b.createModule(.{
        .root_source_file = b.path("src/c_window_bridge.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = revolution.module("rutineset") },
            .{ .name = "zrun", .module = zrun_mod },
        },
    });
    const shared_lib = b.addLibrary(.{
        .name = "converged_ui",
        .linkage = .dynamic,
        .root_module = lib_mod,
    });
    b.installArtifact(shared_lib);

    const tests = b.addTest(.{
        .root_module = native_mod,
    });
    const run_tests = b.addRunArtifact(tests);

    const test_step = b.step("test", "Run Converged native UI engine, zRun bridge, and Revolution RutineSet tests");
    test_step.dependOn(&run_tests.step);
}
