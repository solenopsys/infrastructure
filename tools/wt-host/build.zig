const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const link_libc: ?bool = if (target.result.os.tag == .windows) null else true;

    const xev_dep = b.dependency("libxev", .{
        .target = target,
        .optimize = optimize,
    });
    const platform = b.createModule(.{
        .root_source_file = b.path("src/sys.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = link_libc,
    });
    const core = b.dependency("wt", .{ .target = target, .optimize = optimize, .@"external-platform" = true }).module("wt-core");
    core.addImport("wt-platform", platform);
    const wt_imports: []const std.Build.Module.Import = &.{
        .{ .name = "xev", .module = xev_dep.module("xev") },
        .{ .name = "wt-core", .module = core },
        .{ .name = "wt-platform", .module = platform },
    };

    const wt_module = b.addModule("wt", .{
        .root_source_file = b.path("src/lib.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = link_libc,
        .imports = wt_imports,
    });

    const library = b.addLibrary(.{
        .linkage = .static,
        .name = "wt",
        .root_module = wt_module,
    });
    b.installArtifact(library);

    const bench_module = b.createModule(.{
        .root_source_file = b.path("bench/echo.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = link_libc,
        .imports = &.{.{ .name = "xev", .module = xev_dep.module("xev") }},
    });
    const bench_exe = b.addExecutable(.{
        .name = "http1-echo-bench",
        .root_module = bench_module,
    });
    b.step("bench-echo", "Build the plaintext HTTP/1.1 echo benchmark server").dependOn(&b.addInstallArtifact(bench_exe, .{}).step);
    const run_bench = b.addRunArtifact(bench_exe);
    b.step("run-bench-echo", "Run the plaintext HTTP/1.1 echo benchmark server").dependOn(&run_bench.step);

    const test_filter = b.option([]const []const u8, "test-filter", "Run only tests whose name contains this") orelse &.{};
    const test_exe = b.addTest(.{
        .filters = test_filter,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/test_all.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = link_libc,
            .imports = wt_imports,
        }),
    });
    const run_tests = b.addRunArtifact(test_exe);
    b.step("test", "Run host socket and protocol tests").dependOn(&run_tests.step);

    const h2_test_exe = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/h2_test.zig"),
            .imports = wt_imports,
            .target = target,
            .optimize = optimize,
            .link_libc = link_libc,
        }),
    });
    const run_h2_tests = b.addRunArtifact(h2_test_exe);
    b.step("test-h2", "Run HTTP/2 unit tests").dependOn(&run_h2_tests.step);

    const p2p_test_exe = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/p2p_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = link_libc,
            .imports = wt_imports,
        }),
    });
    const run_p2p_tests = b.addRunArtifact(p2p_test_exe);
    b.step("test-p2p", "Run P2P protocol round-trip integration tests").dependOn(&run_p2p_tests.step);
}
