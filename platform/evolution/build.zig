const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const compiler_dep = b.dependency("fujin_compiler", .{
        .target = target,
        .optimize = optimize,
    });
    const rev_abi_dep = b.dependency("revolution_abi", .{});
    const revolution_dep = b.dependency("revolution", .{});

    const evolution_mod = b.addModule("evolution", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "compiler", .module = compiler_dep.module("compiler") },
            .{ .name = "revolution-abi", .module = rev_abi_dep.module("revolution-abi") },
            .{ .name = "rutineset", .module = revolution_dep.module("rutineset") },
        },
    });

    const tests = b.addTest(.{
        .root_module = evolution_mod,
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.setCwd(b.path("."));

    const test_step = b.step("test", "Run Evolution DAG consensus, crypto-agile auth, and Fujin MCB execution tests");
    test_step.dependOn(&run_tests.step);
}
