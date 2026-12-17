const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const host_sockets = b.option(bool, "host-sockets", "Build the legacy socket RPC API") orelse false;
    const wt = b.dependency("wt", .{
        .target = target,
        .optimize = optimize,
    });
    const revolution = b.dependency("revolution", .{});
    const codec = b.addModule("quic-codec", .{
        .root_source_file = b.path("src/codec.zig"),
        .target = target,
        .optimize = optimize,
    });
    const routine = b.addModule("quic-routine", .{
        .root_source_file = b.path("src/routine.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "wt-core", .module = wt.module("wt-core") },
            .{ .name = "rutineset", .module = revolution.module("rutineset") },
        },
    });

    const native_check = b.createModule(.{
        .root_source_file = b.path("src/routine_check.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "quic-routine", .module = routine }},
    });
    const check_step = b.step("check", "Compile the QUIC routine");
    check_step.dependOn(&b.addObject(.{ .name = "quic_routine_check", .root_module = native_check }).step);

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/routine_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "quic-routine", .module = routine },
            .{ .name = "wt-test-platform", .module = wt.module("wt-test-platform") },
            .{ .name = "rutineset", .module = revolution.module("rutineset") },
        },
    }) });
    b.step("test", "Run the QUIC IPC tests").dependOn(&b.addRunArtifact(tests).step);

    const bench_wt = b.addExecutable(.{
        .name = "bench-wt",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench_wt.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "quic-routine", .module = routine },
                .{ .name = "wt-test-platform", .module = wt.module("wt-test-platform") },
            },
        }),
    });
    b.step("bench-wt", "Benchmark raw native wt QUIC 64 x 1 MiB throughput").dependOn(&b.addRunArtifact(bench_wt).step);

    const bench_wt_echo = b.addExecutable(.{
        .name = "bench-wt-echo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench_wt_echo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "quic-routine", .module = routine },
                .{ .name = "wt-test-platform", .module = wt.module("wt-test-platform") },
            },
        }),
    });
    b.step("bench-wt-echo", "Benchmark raw native wt QUIC Echo req/s (persistent stream vs stream-per-request)").dependOn(&b.addRunArtifact(bench_wt_echo).step);

    if (!host_sockets) return;
    const module = b.addModule("quic-transport", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const wt_host = b.lazyDependency("wt_host", .{ .target = target, .optimize = optimize }) orelse return;
    module.addImport("wt", wt_host.module("wt"));
    module.addImport("quic-codec", codec);
    const lib = b.addLibrary(.{
        .name = "quic_transport",
        .linkage = .static,
        .root_module = module,
    });
    b.installArtifact(lib);
    const check = b.createModule(.{
        .root_source_file = b.path("src/compile_check.zig"),
        .target = target,
        .optimize = optimize,
    });
    check.addImport("quic-transport", module);
    check_step.dependOn(&b.addObject(.{ .name = "quic_transport_check", .root_module = check }).step);

    const bench_kvm = b.addExecutable(.{
        .name = "bench-kvm",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench_kvm_put.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "quic-transport", .module = module }},
        }),
    });
    const bench_options = b.addOptions();
    bench_options.addOption([]const u8, "profile", b.option([]const u8, "profile", "KVM management.json path") orelse "/tmp/detonation-kvm-1node/management.json");
    bench_kvm.root_module.addOptions("bench_options", bench_options);
    b.step("bench-kvm", "Benchmark 256 x 1 MiB binary mosaic.put_raw into live x86_64 KVM node").dependOn(&b.addRunArtifact(bench_kvm).step);

    const bench_kvm_echo = b.addExecutable(.{
        .name = "bench-kvm-echo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bench_kvm_echo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "quic-transport", .module = module }},
        }),
    });
    b.step("bench-kvm-echo", "Benchmark 100k x 64B wt QUIC Echo req/s into live Revolution x86_64 KVM node").dependOn(&b.addRunArtifact(bench_kvm_echo).step);

    const gw_mod = b.createModule(.{
        .root_source_file = b.path("src/gateway_ffi.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "quic-transport", .module = module }},
    });
    const gw_lib = b.addLibrary(.{
        .name = "detonation_gateway",
        .linkage = .dynamic,
        .root_module = gw_mod,
    });
    const gw_install = b.addInstallArtifact(gw_lib, .{});
    b.step("gateway-ffi", "Build native Zig ReleaseFast libdetonation_gateway.so for Python/host gateways").dependOn(&gw_install.step);

    const gw_tests = b.addTest(.{ .root_module = gw_mod });
    b.step("test-gateway-ffi", "Run gateway_ffi unit tests").dependOn(&b.addRunArtifact(gw_tests).step);
}
