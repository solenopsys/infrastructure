const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    module.link_libc = true;

    const lib = b.addLibrary(.{
        .name = "buddy",
        .root_module = module,
        .linkage = .static,
    });
    b.installArtifact(lib);

    const ffi_module = b.createModule(.{
        .root_source_file = b.path("src/c_api.zig"),
        .target = target,
        .optimize = optimize,
    });
    ffi_module.link_libc = true;
    const ffi_lib = b.addLibrary(.{
        .name = "buddy_c",
        .root_module = ffi_module,
        .linkage = .dynamic,
    });
    b.installArtifact(ffi_lib);

    const test_module = b.createModule(.{
        .root_source_file = b.path("src/store.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_module.link_libc = true;
    const tests = b.addTest(.{ .root_module = test_module });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run buddy storage tests and generated workload");
    test_step.dependOn(&run_tests.step);
}
