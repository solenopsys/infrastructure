const std = @import("std");

pub fn build(b: *std.Build) void {
    const zrun_sources = b.dependency("zrun", .{}).namedLazyPath("sources");
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const rev = b.dependency("revolution", .{});
    const root = b.addModule("media-gateway", .{ .root_source_file = b.path("src/root.zig"), .target = target, .optimize = optimize });
    root.addImport("rutineset", rev.module("rutineset"));
    root.addImport("zrun", b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig"), .target = target, .optimize = optimize }));
    const host = b.graph.host;
    const opts = b.addOptions();
    opts.addOption(bool, "codegen_embed", false);
    opts.addOption([]const u8, "fallback_html_version", "");
    const ts = b.createModule(.{ .root_source_file = b.path("../../libs/transplit/src/main.zig"), .target = host });
    ts.addImport("bun", ts);
    ts.addImport("build_options", opts.createModule());
    const tool = b.createModule(.{ .root_source_file = b.path("src/compile_policy.zig"), .target = host });
    tool.addImport("transplit", ts);
    tool.addImport("zrun", b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig"), .target = host }));
    const compile = b.addRunArtifact(b.addExecutable(.{ .name = "media-policy", .root_module = tool }));
    compile.addFileArg(b.path("src/workers/policy.ts"));
    root.addAnonymousImport("policy.zbc", .{ .root_source_file = compile.addOutputFileArg("policy.zbc") });
    b.installArtifact(b.addLibrary(.{ .name = "media_gateway", .linkage = .static, .root_module = root }));
}
