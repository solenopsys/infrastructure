const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const revolution = b.dependency("revolution", .{});
    const shared = revolution.module("revolution-abi");
    const with_kv = b.option(bool, "vsr-kv", "Build the VSR and Behemoth integration") orelse false;
    if (with_kv) {
        const vsr = b.lazyDependency("vsr", .{ .target = target, .optimize = optimize }) orelse return;
        const behemoth = b.lazyDependency("behemoth", .{ .target = target, .optimize = optimize }) orelse return;
        const kv_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("src/replicated_kv_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vsr", .module = vsr.module("vsr") },
                .{ .name = "behemoth", .module = behemoth.module("behemoth") },
                .{ .name = "behemoth-revolution", .module = behemothVolume(b, behemoth, shared) },
                .{ .name = "revolution-abi", .module = shared },
            },
        }) });
        b.step("test-vsr-kv", "Test VSR failover and durable Behemoth state").dependOn(&b.addRunArtifact(kv_tests).step);
    }
    const disk_revolution = b.dependency("revolution", .{ .@"baremetal-arch" = .aarch64 });
    addDiskBoot(b, disk_revolution, false);
    const runtime = revolution.module("rutineset");
    const app = b.addModule("detonation", .{
        .root_source_file = b.path("src/root.zig"),
        .imports = &.{.{ .name = "rutineset", .module = runtime }},
    });

    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "rutineset", .module = runtime }},
    }) });
    tests.root_module.addImport("quic-test", b.createModule(.{ .root_source_file = b.path("src/no_quic_mesh.zig") }));
    b.step("test", "Test the local Detonation services").dependOn(&b.addRunArtifact(tests).step);

    const mesh_enabled = b.option(bool, "quic-mesh", "Include the three-guest QUIC scenario") orelse false;
    if (mesh_enabled or with_kv) {
        const kernel = revolution.module("qemu_kernel");
        const options = .{ .target = kernel.resolved_target.?, .optimize = kernel.optimize.? };
        const transport = b.lazyDependency("quic_transport", options) orelse return;
        const wt = b.lazyDependency("wt", options) orelse return;
        const cluster = if (with_kv) blk: {
            const vsr = b.lazyDependency("vsr", options) orelse return;
            const behemoth = b.lazyDependency("behemoth", options) orelse return;
            addDiskBoot(b, revolution, true);
            break :blk b.createModule(.{
                .root_source_file = b.path("src/cluster_guest.zig"),
                .target = options.target,
                .optimize = options.optimize,
                .imports = &.{
                    .{ .name = "quic-codec", .module = transport.module("quic-codec") },
                    .{ .name = "rutineset", .module = runtime },
                    .{ .name = "vsr", .module = vsr.module("vsr") },
                    .{ .name = "behemoth", .module = behemoth.module("behemoth") },
                    .{ .name = "behemoth-revolution", .module = behemothVolume(b, behemoth, shared) },
                    .{ .name = "revolution-abi", .module = shared },
                    .{ .name = "disk-client", .module = revolution.module("disk-client") },
                    .{ .name = "ipc_abi", .module = runtime.import_table.get("ipc_abi").? },
                },
            });
        } else b.createModule(.{ .root_source_file = b.path("src/no_quic_mesh.zig") });
        app.addImport("quic-test", b.createModule(.{
            .root_source_file = b.path("src/quic_mesh.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "rutineset", .module = runtime },
                .{ .name = "quic-routine", .module = transport.module("quic-routine") },
                .{ .name = "wt-core", .module = wt.module("wt-core") },
                .{ .name = "net_abi", .module = revolution.module("qemu_net_abi") },
                .{ .name = "cluster-guest", .module = cluster },
            },
        }));
        if (!with_kv) {
            const mesh = b.addSystemCommand(&.{"python3"});
            mesh.addFileArg(revolution.path("tools/qemu_mesh_test.py"));
            mesh.addArg("--quic");
            mesh.addFileArg(revolution.namedLazyPath("qemu_kernel"));
            mesh.addFileArg(revolution.namedLazyPath("virtio_net_mcb"));
            b.step("qemu-quic-mesh-test", "Verify QUIC streams among three Revolution guests").dependOn(&mesh.step);
        }
    } else {
        app.addImport("quic-test", b.createModule(.{ .root_source_file = b.path("src/no_quic_mesh.zig") }));
    }

    revolution.module("qemu_kernel").addImport("boot_rutines", app);
    const qemu = b.addSystemCommand(&.{
        "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu",  "cortex-a53",
        "-smp",                "4",        "-m",                 "256M",  "-nographic",
        "-monitor",            "none",     "-serial",            "stdio", "-kernel",
    });
    qemu.addFileArg(revolution.namedLazyPath("qemu_kernel"));
    qemu.expectStdOutMatch("RUTINESET BOOT PASS");
    b.step("qemu-test", "Boot Detonation RutineSets on Revolution").dependOn(&qemu.step);
}

fn addDiskBoot(b: *std.Build, revolution: *std.Build.Dependency, cluster: bool) void {
    const kernel = revolution.module("qemu_kernel");
    const shared = revolution.module("revolution-abi");
    const abi = b.createModule(.{
        .root_source_file = revolution.path("src/disk_boot_abi.zig"),
        .imports = &.{.{ .name = "revolution-abi", .module = shared }},
    });
    const runtime = revolution.module("rutineset");
    const no_quic = b.createModule(.{ .root_source_file = b.path("src/no_quic_mesh.zig") });
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "disk_boot_abi", .module = abi },
        .{ .name = "revolution-abi", .module = shared },
        .{ .name = "rutineset", .module = runtime },
        .{ .name = "quic-test", .module = no_quic },
        .{ .name = "storage_abi", .module = revolution.module("qemu_storage_abi") },
        .{ .name = "ipc_abi", .module = runtime.import_table.get("ipc_abi").? },
    };
    const owner = diskProgram(b, revolution, kernel, "boot-owner", "src/disk_owner.zig", imports, null);
    const pack = b.addSystemCommand(&.{"python3"});
    pack.addFileArg(revolution.path("tools/make_boot_disk.py"));
    pack.addFileArg(revolution.namedLazyPath("disk_boot_writer"));
    pack.addFileArg(revolution.namedLazyPath("disk_boot_efi"));
    pack.addFileArg(revolution.namedLazyPath("qemu_kernel"));
    pack.addFileArg(owner);
    const image_name = if (cluster) "detonation-kv.img" else "detonation.img";
    const image = pack.addOutputFileArg(image_name);
    const services = .{
        .{ "bootstrap", 20, 1 },
        .{ "monitor", 21, 1 },
        .{ "ptah", 22, 3 },
        .{ "host-router", 23, 1 },
        .{ "gates", 24, 1 },
        .{ "mosaic", 25, 1 },
        .{ "scenario-client", 1, 1 },
        .{ "scenario-worker", 2, 0 },
    };
    inline for (services, 0..) |service, index| {
        const options = b.addOptions();
        options.addOption(usize, "index", index);
        const program = diskProgram(b, revolution, kernel, service[0], "src/disk_service.zig", imports, options);
        pack.addPrefixedFileArg(b.fmt("{d}:{d}=", .{ service[1], service[2] }), program);
    }
    pack.addArg("--disk-driver");
    pack.addFileArg(revolution.namedLazyPath("virtio_blk_mcb"));
    const install = b.addInstallFile(image, image_name);
    if (cluster) {
        pack.addArg("--network-driver");
        pack.addFileArg(revolution.namedLazyPath("virtio_net_mcb"));
        pack.addArgs(&.{ "--data-mib", "96" });
        const test_cluster = b.addSystemCommand(&.{"python3"});
        test_cluster.addFileArg(b.path("tools/qemu_kv_cluster.py"));
        test_cluster.addFileArg(image);
        b.step("boot-kv-disk", "Build the Buddy disk template for the VSR KV cluster").dependOn(&install.step);
        b.step("qemu-vsr-kv-test", "Verify a three-guest VSR KV quorum, failover and restart").dependOn(&test_cluster.step);
        const test_ptah = b.addSystemCommand(&.{"python3"});
        test_ptah.addFileArg(b.path("tools/qemu_kv_cluster.py"));
        test_ptah.addFileArg(image);
        test_ptah.addArg("--ptah");
        b.step("qemu-ptah-test", "Verify Ptah node APIs over WT with replicated assignments").dependOn(&test_ptah.step);
        return;
    }
    b.step("boot-disk", "Build the Detonation disk with separately packed services").dependOn(&install.step);

    const verify = b.addSystemCommand(&.{"python3"});
    verify.addFileArg(revolution.path("tools/qemu_boot_disk_test.py"));
    verify.addFileArg(image);
    verify.addArg("--detonation");
    if (b.option([]const u8, "aavmf-firmware", "AArch64 UEFI firmware for the boot test")) |firmware| {
        verify.addArg("--firmware");
        verify.addFileArg(.{ .cwd_relative = firmware });
    }
    b.step("qemu-boot-disk-test", "Cold boot Detonation services from a Buddy disk").dependOn(&verify.step);
}

fn diskProgram(
    b: *std.Build,
    revolution: *std.Build.Dependency,
    kernel: *std.Build.Module,
    name: []const u8,
    source: []const u8,
    imports: []const std.Build.Module.Import,
    options: ?*std.Build.Step.Options,
) std.Build.LazyPath {
    const module = b.createModule(.{
        .root_source_file = b.path(source),
        .target = kernel.resolved_target,
        .optimize = .ReleaseSmall,
        .pic = true,
        .imports = imports,
    });
    if (options) |service| module.addOptions("service", service);
    const executable = b.addExecutable(.{ .name = name, .root_module = module });
    executable.setLinkerScript(revolution.path("tools/native_block.ld"));
    executable.entry = .disabled;
    const pack = b.addSystemCommand(&.{"python3"});
    pack.addFileArg(revolution.path("tools/pack_mcb.py"));
    pack.addFileArg(executable.getEmittedBin());
    return pack.addOutputFileArg(b.fmt("{s}.mcb", .{name}));
}

fn behemothVolume(b: *std.Build, behemoth: *std.Build.Dependency, abi: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = behemoth.path("src/storage/revolution.zig"),
        .imports = &.{
            .{ .name = "behemoth", .module = behemoth.module("behemoth") },
            .{ .name = "revolution-abi", .module = abi },
        },
    });
}
