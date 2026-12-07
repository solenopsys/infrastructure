const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("metagraph", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const block_ipc = b.createModule(.{
        .root_source_file = b.path("../../libs/ptah-block-ipc/block_ipc.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const cli_module = b.createModule(.{
        .root_source_file = b.path("src/cli.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    cli_module.addImport("metagraph", module);
    cli_module.addImport("block_ipc", block_ipc);
    const cli = b.addExecutable(.{ .name = "metagraph-schema", .root_module = cli_module });
    b.installArtifact(cli);

    const tests = b.addTest(.{ .root_module = module });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run metagraph tests");
    test_step.dependOn(&run_tests.step);
}
