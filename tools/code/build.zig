const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const block_ipc = b.createModule(.{
        .root_source_file = b.path("../../libs/ptah-block-ipc/block_ipc.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const module = b.addModule("code", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addImport("block_ipc", block_ipc);
    const library = b.addLibrary(.{
        .name = "code",
        .root_module = module,
        .linkage = .static,
    });
    b.installArtifact(library);

    const plugin_module = b.createModule(.{
        .root_source_file = b.path("src/plugin.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    plugin_module.addImport("code", module);
    plugin_module.addImport("plugin_abi", b.createModule(.{
        .root_source_file = b.path("../../libs/plugin-abi/src/root.zig"),
        .target = target,
        .optimize = optimize,
    }));
    const plugin = b.addLibrary(.{ .name = "code", .linkage = .dynamic, .root_module = plugin_module });
    b.installArtifact(plugin);

    const cli_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    cli_module.addImport("code", module);
    const exe = b.addExecutable(.{ .name = "code", .root_module = cli_module });
    b.installArtifact(exe);

    const tests = b.addTest(.{ .root_module = module });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run CODE core and service tests");
    test_step.dependOn(&run_tests.step);
}
