const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const core = b.addModule("vsr-core", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const tests = b.addTest(.{ .root_module = core });
    b.step("test", "Run VSR core tests").dependOn(&b.addRunArtifact(tests).step);
    const donor = b.dependency("donor", .{ .target = target, .optimize = optimize });
    const baseline = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/baseline.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "vsr", .module = donor.module("vsr") }},
    }) });
    b.step("test-baseline", "Run contract tests on the donor VSR").dependOn(&b.addRunArtifact(baseline).step);
    const candidate = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/new_engine.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "vsr-core", .module = core }},
    }) });
    const contract_step = b.step("test-contract", "Run the shared contract against both engines");
    contract_step.dependOn(&b.addRunArtifact(baseline).step);
    contract_step.dependOn(&b.addRunArtifact(candidate).step);
}
