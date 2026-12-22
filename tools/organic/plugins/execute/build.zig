const std = @import("std");

pub fn build(b: *std.Build) void {
	const target = b.standardTargetOptions(.{});
	const optimize = b.standardOptimizeOption(.{});
	const module = b.createModule(.{
		.root_source_file = b.path("src/plugin.zig"),
		.target = target,
		.optimize = optimize,
		.link_libc = true,
	});
	module.addImport("plugin_abi", b.createModule(.{
		.root_source_file = b.path("../../../../libs/plugin-abi/src/root.zig"),
		.target = target,
		.optimize = optimize,
	}));
	b.installArtifact(b.addLibrary(.{ .name = "execute", .linkage = .dynamic, .root_module = module }));
}
