const std = @import("std");

pub fn build(b: *std.Build) void {
    const zrun_sources = b.dependency("zrun", .{}).namedLazyPath("sources");
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const exe = b.addExecutable(.{
        .name = "organic",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const zrun = b.createModule(.{
        .root_source_file = zrun_sources.path(b, "src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    exe.root_module.addImport("zrun", zrun);
    exe.root_module.addImport("plugin_abi", b.createModule(.{
        .root_source_file = b.path("../../libs/plugin-abi/src/root.zig"),
        .target = target,
        .optimize = optimize,
    }));
    const cli_ui = b.createModule(.{
        .root_source_file = b.path("../organic-ui/src/plugin.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    exe.root_module.addImport("cli-ui", cli_ui);
    const buddy = b.createModule(.{
        .root_source_file = b.path("../../platform/buddy/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const wt = b.dependency("wt", .{ .target = target, .optimize = optimize }).module("wt");
    const quic_transport = b.dependency("quic_transport", .{ .target = target, .optimize = optimize, .@"host-sockets" = true }).module("quic-transport");
    const lz4_dep = b.dependency("lz4", .{ .target = target, .optimize = optimize });
    exe.root_module.addImport("buddy", buddy);
    exe.root_module.addImport("wt", wt);
    exe.root_module.addImport("quic-transport", quic_transport);
    exe.root_module.linkLibrary(lz4_dep.artifact("lz4"));
    exe.root_module.link_libc = true;
    exe.root_module.linkSystemLibrary("dl", .{});
    b.installArtifact(exe);
    b.installBinFile("organic.json", "organic.json");
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run Organic through zRun").dependOn(&run.step);
}
