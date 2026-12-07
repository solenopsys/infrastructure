const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const platform = b.createModule(.{ .root_source_file = b.path("src/platform.zig"), .target = target, .optimize = optimize });
    const external_platform = b.option(bool, "external-platform", "Embedding package supplies the wt-platform module") orelse false;
    const core = b.addModule("wt-core", .{
        .root_source_file = b.path("src/quic_core.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (!external_platform) core.addImport("wt-platform", platform);

    const test_platform = b.addModule("wt-test-platform", .{
        .root_source_file = b.path("src/test_platform.zig"),
        .target = target,
        .optimize = optimize,
    });
    const run_core_tests = b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/quic_core_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "wt-platform", .module = platform },
                .{ .name = "wt-test-platform", .module = test_platform },
            },
        }),
    }));
    const test_step = b.step("test", "Run QUIC protocol tests");
    test_step.dependOn(&run_core_tests.step);
}
