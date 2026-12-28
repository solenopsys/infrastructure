const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const build_options = b.addOptions();
    build_options.addOption(bool, "codegen_embed", false);
    build_options.addOption([]const u8, "fallback_html_version", "");
    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    exe_mod.addImport("bun", exe_mod);
    exe_mod.addImport("build_options", build_options.createModule());

    const exe = b.addExecutable(.{ .name = "transplit", .root_module = exe_mod });
    b.installArtifact(exe);

    const plugin_mod = b.createModule(.{
        .root_source_file = b.path("src/plugin.zig"),
        .target = target,
        .optimize = optimize,
    });
    const transplit_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    transplit_mod.addImport("bun", transplit_mod);
    plugin_mod.addImport("transplit", transplit_mod);
    plugin_mod.addImport("plugin_abi", b.createModule(.{
        .root_source_file = b.path("../../libs/plugin-abi/src/root.nz"),
        .target = target,
        .optimize = optimize,
    }));
    const plugin = b.addLibrary(.{ .name = "transplit", .linkage = .dynamic, .root_module = plugin_mod });
    b.installArtifact(plugin);
}
