const std = @import("std");

pub fn build(b: *std.Build) void {
    const zrun_sources = b.dependency("zrun", .{}).namedLazyPath("sources");
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const kvm_x86 = b.option(bool, "kvm-x86", "Build Detonation guest for x86_64 KVM microvm") orelse false;
    const device_config = b.option([]const u8, "device-config", "Revolution guest device discovery config file") orelse "platforms/qemu_x86_64.zig";
    const hardware_crypto = b.option(bool, "hardware-crypto", "Use CPU AES and SHA extensions") orelse true;
    const pin = b.option([]const u8, "cluster-pin", "Hex cluster identity followed by Ed25519 public key");
    const with_kv = b.option(bool, "vsr-kv", "Build the VSR and Behemoth integration") orelse false;
    const mesh_enabled = b.option(bool, "quic-mesh", "Include the three-guest QUIC scenario") orelse false;
    // The QUIC receive path and nested TLS handshake share the boot CPU stack.
    const default_stack_kib: u32 = if (mesh_enabled or with_kv) 1024 else 512;
    const boot_stack_kib = b.option(u32, "qemu-boot-stack-kib", "AArch64 boot CPU stack size for QEMU (256, 512 or 1024 KiB)") orelse default_stack_kib;
    const revolution = if (kvm_x86)
        b.dependency("revolution", .{ .@"baremetal-arch" = .x86_64, .@"hardware-crypto" = hardware_crypto, .@"device-config" = device_config })
    else
        b.dependency("revolution", .{ .@"hardware-crypto" = hardware_crypto, .@"qemu-boot-stack-kib" = boot_stack_kib });
    const shared = revolution.module("revolution-abi");
    if (pin != null and !with_kv) @panic("cluster-pin requires -Dvsr-kv=true");
    if (with_kv) {
        const vsr_core = b.lazyDependency("vsr_core", .{ .target = target, .optimize = optimize }) orelse return;
        const behemoth = b.lazyDependency("behemoth", .{ .target = target, .optimize = optimize }) orelse return;
        const kv_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("src/cluster/replicated_kv_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vsr", .module = vsr_core.module("vsr-core") },
                .{ .name = "vsr-core", .module = vsr_core.module("vsr-core") },
                .{ .name = "behemoth", .module = behemoth.module("behemoth") },
                .{ .name = "block-store", .module = revolution.module("block-store") },
                .{ .name = "behemoth-revolution", .module = behemothVolume(b, behemoth, shared) },
                .{ .name = "revolution-abi", .module = shared },
            },
        }) });
        kv_tests.root_module.addImport("rutineset", revolution.module("rutineset"));
        kv_tests.root_module.addImport("zrun", b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig") }));
        b.step("test-vsr-kv", "Test VSR failover and durable Behemoth state").dependOn(&b.addRunArtifact(kv_tests).step);
        const core_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("src/cluster/vsr_core_kv_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vsr", .module = vsr_core.module("vsr-core") },
                .{ .name = "vsr-core", .module = vsr_core.module("vsr-core") },
                .{ .name = "behemoth", .module = behemoth.module("behemoth") },
                .{ .name = "block-store", .module = revolution.module("block-store") },
                .{ .name = "behemoth-revolution", .module = behemothVolume(b, behemoth, shared) },
                .{ .name = "revolution-abi", .module = shared },
                .{ .name = "rutineset", .module = revolution.module("rutineset") },
                .{ .name = "zrun", .module = b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig") }) },
            },
        }) });
        b.step("test-vsr-core-kv", "Test VSR core against Detonation Behemoth state").dependOn(&b.addRunArtifact(core_tests).step);
    }
    if (!kvm_x86) addDiskBoot(b, revolution, false, false, false);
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
    tests.root_module.addImport("quic-test", b.createModule(.{ .root_source_file = b.path("src/network/no_quic_mesh.zig") }));
    const test_step = b.step("test", "Test the local Detonation services");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    const engine = b.lazyDependency("behemoth", .{ .target = target, .optimize = optimize }) orelse return;
    const bh = b.addModule("behemoth-rutines", .{
        .root_source_file = b.path("../../rutines/behemoth/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = runtime },
            .{ .name = "behemoth", .module = engine.module("behemoth") },
        },
    });
    const linked = b.addModule("detonation-linked", .{
        .root_source_file = b.path("src/linked.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = runtime },
            .{ .name = "quic-test", .module = b.createModule(.{ .root_source_file = b.path("src/network/no_quic_mesh.zig") }) },
            .{ .name = "behemoth-rutines", .module = bh },
            .{ .name = "behemoth", .module = engine.module("behemoth") },
        },
    });
    const uplink_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/membrane/membrane_uplink.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "behemoth", .module = engine.module("behemoth") },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(uplink_tests).step);

    const host_expansion = b.createModule(.{
        .root_source_file = b.path("../expansion/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "rutineset", .module = runtime }},
    });
    host_expansion.addImport("behemoth", engine.module("behemoth"));
    const host_membrane = b.createModule(.{
        .root_source_file = b.path("../membrane/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = runtime },
            .{ .name = "behemoth", .module = engine.module("behemoth") },
            .{ .name = "expansion", .module = host_expansion },
        },
    });
    // The workflow uses the JavaScript-compatible TypeScript subset accepted by zRun.
    const compiler = b.addExecutable(.{
        .name = "zrun-compile",
        .root_module = b.createModule(.{
            .root_source_file = zrun_sources.path(b, "src/compile_main.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseFast,
        }),
    });
    const compile_certificates = b.addRunArtifact(compiler);
    compile_certificates.addFileArg(b.path("services/certificates.ts"));
    const certificate_code = compile_certificates.captureStdOut(.{});
    const contour_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/membrane/membrane_contour.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "behemoth", .module = engine.module("behemoth") },
            .{ .name = "expansion", .module = host_expansion },
            .{ .name = "membrane", .module = host_membrane },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(contour_tests).step);

    const certificate_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/network/certificates.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    certificate_tests.root_module.addImport("membrane-contour", contour_tests.root_module);
    certificate_tests.root_module.addImport("zrun", b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig") }));
    certificate_tests.root_module.addAnonymousImport("certificates.zbc", .{ .root_source_file = certificate_code });
    test_step.dependOn(&b.addRunArtifact(certificate_tests).step);

    const lz4_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/network/http/lz4_routine.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "rutineset", .module = runtime }},
    }) });
    test_step.dependOn(&b.addRunArtifact(lz4_tests).step);

    const eth_bridge_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tools/eth_bridge.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    test_step.dependOn(&b.addRunArtifact(eth_bridge_tests).step);

    const http_app_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/network/http/http_app.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = runtime },
            .{ .name = "revolution-abi", .module = shared },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(http_app_tests).step);

    const guest_heap_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/runtime/guest_heap.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    test_step.dependOn(&b.addRunArtifact(guest_heap_tests).step);

    const bh_step = b.step("test-behemoth", "Test linked Behemoth shards on Revolution");
    for ([_]*std.Build.Module{ bh, linked }) |mod| {
        bh_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = mod })).step);
    }
    test_step.dependOn(bh_step);

    if (!kvm_x86) {
        const arm = revolution.module("qemu_kernel").resolved_target.?;
        const guest_db = b.lazyDependency("behemoth", .{ .target = arm, .optimize = std.builtin.OptimizeMode.ReleaseSmall }) orelse return;
        const fragment = b.createModule(.{ .root_source_file = b.path("../../rutines/behemoth/src/fragment.zig"), .imports = &.{
            .{ .name = "behemoth", .module = guest_db.module("behemoth") },
            .{ .name = "rutineset", .module = runtime },
        } });
        const probe = b.addExecutable(.{ .name = "behemoth-probe", .root_module = b.createModule(.{
            .root_source_file = b.path("src/behemoth/behemoth_guest.zig"),
            .target = arm,
            .optimize = .ReleaseSmall,
            .imports = &.{
                .{ .name = "fragment", .module = fragment },
                .{ .name = "behemoth", .module = guest_db.module("behemoth") },
                .{ .name = "behemoth-revolution", .module = behemothVolume(b, guest_db, shared) },
                .{ .name = "rutineset", .module = runtime },
            },
        }) });
        probe.root_module.addAssemblyFile(b.path("tools/behemoth_boot.S"));
        probe.setLinkerScript(revolution.path("src/hal/qemu_aarch64/linker.ld"));
        probe.entry = .disabled;
        const crash = b.addSystemCommand(&.{"python3"});
        crash.addFileArg(b.path("tools/qemu_behemoth.py"));
        crash.addArtifactArg(probe);
        b.step("qemu-behemoth-test", "Interrupt and recover Behemoth catalog publications").dependOn(&crash.step);
    }

    const jobs_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/cluster/control/jobs.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "rutineset", .module = runtime }, .{ .name = "revolution-abi", .module = shared } },
    }) });
    test_step.dependOn(&b.addRunArtifact(jobs_tests).step);

    if (mesh_enabled or with_kv) {
        const kernel = revolution.module("qemu_kernel");
        const options = .{ .target = kernel.resolved_target.?, .optimize = kernel.optimize.? };
        const transport = b.lazyDependency("quic_transport", options) orelse return;
        const wt = b.lazyDependency("wt", options) orelse return;
        const guest_heap_mod = b.createModule(.{
            .root_source_file = b.path("src/runtime/guest_heap.zig"),
            .target = options.target,
            .optimize = options.optimize,
        });
        const cluster = if (with_kv) blk: {
            const vsr_core = b.lazyDependency("vsr_core", options) orelse return;
            const behemoth = b.lazyDependency("behemoth", options) orelse return;
            if (!kvm_x86) addDiskBoot(b, revolution, true, boot_stack_kib == 256, false) else addDiskBoot(b, revolution, true, false, true);
            const guest = b.createModule(.{
                .root_source_file = b.path("src/cluster/cluster_guest.zig"),
                .target = options.target,
                .optimize = options.optimize,
                .imports = &.{
                    .{ .name = "quic-codec", .module = transport.module("quic-codec") },
                    .{ .name = "rutineset", .module = runtime },
                .{ .name = "guest-heap", .module = guest_heap_mod },
                    .{ .name = "vsr", .module = vsr_core.module("vsr-core") },
                    .{ .name = "vsr-core", .module = vsr_core.module("vsr-core") },
                    .{ .name = "behemoth", .module = behemoth.module("behemoth") },
                    .{ .name = "block-store", .module = revolution.module("block-store") },
                    .{ .name = "behemoth-revolution", .module = behemothVolume(b, behemoth, shared) },
                    .{ .name = "revolution-abi", .module = shared },
                    .{ .name = "ipc_abi", .module = runtime.import_table.get("ipc_abi").? },
                    .{ .name = "guest-heap", .module = guest_heap_mod },
                },
            });
            const volumes = b.addOptions();
            const kv_mib = b.option(u32, "kv-mib", "Behemoth volume size in MiB for a new disk") orelse 128;
            if (kv_mib < 16 or kv_mib > 1024) @panic("kv-mib must be between 16 and 1024");
            volumes.addOption(u32, "kv_mib", kv_mib);
            guest.addOptions("volumes", volumes);
            const trust = b.addOptions();
            var bytes: [64]u8 = @splat(0);
            if (pin) |hex| {
                if (hex.len != 128) @panic("expected 128 hex digits");
                _ = std.fmt.hexToBytes(&bytes, hex) catch @panic("invalid cluster pin");
                if (std.mem.allEqual(u8, bytes[32..], 0)) @panic("empty signing key");
            }
            trust.addOption(bool, "enabled", pin != null);
            trust.addOption([64]u8, "bytes", bytes);
            guest.addOptions("trust", trust);
            guest.addImport("zrun", b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig") }));
            break :blk guest;
        } else b.createModule(.{ .root_source_file = b.path("src/network/no_quic_mesh.zig") });
        const guest_behemoth = b.lazyDependency("behemoth", options) orelse return;
        const guest_expansion = b.createModule(.{
            .root_source_file = b.path("../expansion/src/root.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{.{ .name = "rutineset", .module = runtime }},
        });
        guest_expansion.addImport("behemoth", guest_behemoth.module("behemoth"));
        const guest_membrane = b.createModule(.{
            .root_source_file = b.path("../membrane/src/root.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "rutineset", .module = runtime },
                .{ .name = "guest-heap", .module = guest_heap_mod },
                .{ .name = "behemoth", .module = guest_behemoth.module("behemoth") },
                .{ .name = "expansion", .module = guest_expansion },
            },
        });
        const contour_mod = b.createModule(.{
            .root_source_file = b.path("src/membrane/membrane_contour.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "behemoth", .module = guest_behemoth.module("behemoth") },
                .{ .name = "expansion", .module = guest_expansion },
                .{ .name = "membrane", .module = guest_membrane },
            },
        });
        const quic_routine_mod = b.createModule(.{
            .root_source_file = transport.path("src/routine.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "wt-core", .module = wt.module("wt-core") },
                .{ .name = "rutineset", .module = runtime },
            },
        });
        const mesh_module = b.createModule(.{
            .root_source_file = b.path("src/network/quic_mesh.zig"),
            .target = options.target,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "rutineset", .module = runtime },
                .{ .name = "guest-heap", .module = guest_heap_mod },
                .{ .name = "quic-routine", .module = quic_routine_mod },
                .{ .name = "quic-codec", .module = transport.module("quic-codec") },
                .{ .name = "wt-core", .module = wt.module("wt-core") },
                .{ .name = "net_abi", .module = revolution.module("qemu_net_abi") },
                .{ .name = "tcp-service", .module = revolution.module("tcp-service") },
                .{ .name = "ipc_abi", .module = runtime.import_table.get("ipc_abi").? },
                .{ .name = "revolution-abi", .module = shared },
                .{ .name = "cluster-guest", .module = cluster },
                .{ .name = "membrane-contour", .module = contour_mod },
            },
        });
        const gate_options = b.addOptions();
        gate_options.addOption([]const u8, "certificate_request", b.option([]const u8, "gate-certificate", "Gate ACME request JSON (public configuration only)") orelse "");
        mesh_module.addOptions("gate_options", gate_options);
        mesh_module.addAnonymousImport("certificates.zbc", .{ .root_source_file = certificate_code });
        mesh_module.addImport("zrun", if (with_kv) cluster.import_table.get("zrun").? else b.createModule(.{ .root_source_file = zrun_sources.path(b, "src/root.zig") }));
        app.addImport("quic-test", mesh_module);
        if (!with_kv) {
            const mesh = b.addSystemCommand(&.{"python3"});
            mesh.addFileArg(revolution.path("tools/qemu_mesh_test.py"));
            mesh.addArg("--quic");
            mesh.addFileArg(revolution.namedLazyPath("qemu_kernel"));
            mesh.addFileArg(revolution.namedLazyPath("virtio_net_mcb"));
            b.step("qemu-quic-mesh-test", "Verify QUIC streams among three Revolution guests").dependOn(&mesh.step);

            const contour_cmd = b.addSystemCommand(&.{"python3"});
            contour_cmd.addFileArg(b.path("tools/qemu_membrane_contour_test.py"));
            contour_cmd.addFileArg(revolution.namedLazyPath("qemu_kernel"));
            contour_cmd.addFileArg(revolution.namedLazyPath("virtio_net_mcb"));
            b.step("qemu-membrane-contour-test", "Verify 3-VM User <-> Membrane Gate <-> Expansion Citadel over WT/QUIC").dependOn(&contour_cmd.step);
        }
        if (kvm_x86 and with_kv) {
            const eth_bridge = b.addExecutable(.{
                .name = "eth-bridge",
                .root_module = b.createModule(.{
                    .root_source_file = b.path("tools/eth_bridge.zig"),
                    .target = b.graph.host,
                    .optimize = .ReleaseFast,
                }),
            });
            const kvm_launcher = b.addExecutable(.{
                .name = "detonation-kvm",
                .root_module = b.createModule(.{
                    .root_source_file = b.path("tools/detonation_kvm.zig"),
                    .target = b.graph.host,
                    .optimize = .ReleaseFast,
                }),
            });
            b.installArtifact(eth_bridge);
            b.installArtifact(kvm_launcher);
            const node_dir = b.option([]const u8, "node-dir", "Directory for x86_64 KVM standalone node state") orelse ".zig-cache/detonation-kvm-node";
            const wt_port = b.option(u16, "wt-port", "Host UDP port for WT + HTTP/3 ingress (0 = ephemeral)") orelse 0;
            const run_kvm = b.addRunArtifact(kvm_launcher);
            run_kvm.addFileArg(revolution.namedLazyPath("qemu_kernel"));
            run_kvm.addFileArg(revolution.namedLazyPath("disk_boot_owner"));
            run_kvm.addFileArg(revolution.namedLazyPath("virtio_blk_mcb"));
            run_kvm.addFileArg(revolution.namedLazyPath("virtio_net_mcb"));
            run_kvm.addFileArg(revolution.namedLazyPath("hw_mcb"));
            run_kvm.addFileArg(b.path("../../rutines/wt/src/tls/test_certs.zig"));
            run_kvm.addArtifactArg(eth_bridge);
            run_kvm.addArg(node_dir);
            run_kvm.addArg(b.fmt("{d}", .{wt_port}));
            b.step("qemu-node-kvm", "Run Detonation node(s) on x86_64 KVM microvm with WT + HTTP/3").dependOn(&run_kvm.step);
        }
    } else {
        app.addImport("quic-test", b.createModule(.{ .root_source_file = b.path("src/network/no_quic_mesh.zig") }));
    }

    revolution.module("qemu_kernel").addImport("boot_rutines", app);
    const image_install = b.addInstallFile(revolution.namedLazyPath("qemu_kernel"), "bin/detonation-kernel");
    b.step("kernel", "Build the Detonation guest kernel").dependOn(&image_install.step);
    const qemu = b.addSystemCommand(&.{
        "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu",  "cortex-a53",
        "-smp",                "4",        "-m",                 "256M",  "-nographic",
        "-monitor",            "none",     "-serial",            "stdio", "-kernel",
    });
    qemu.addFileArg(revolution.namedLazyPath("qemu_kernel"));
    qemu.expectStdOutMatch("RUTINESET BOOT PASS");
    b.step("qemu-test", "Boot Detonation RutineSets on Revolution").dependOn(&qemu.step);
}

fn addDiskBoot(b: *std.Build, revolution: *std.Build.Dependency, cluster: bool, small_stack: bool, aws_x86: bool) void {
    _ = small_stack;
    const kernel = revolution.module("qemu_kernel");
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "rutineset", .module = revolution.module("rutineset") },
        .{ .name = "quic-test", .module = b.createModule(.{ .root_source_file = b.path("src/network/no_quic_mesh.zig") }) },
    };
    const pack = b.addSystemCommand(&.{"python3"});
    pack.addFileArg(revolution.path("tools/make_boot_disk.py"));
    pack.addFileArg(revolution.namedLazyPath("disk_boot_writer"));
    pack.addFileArg(revolution.namedLazyPath("disk_boot_efi"));
    pack.addFileArg(revolution.namedLazyPath("qemu_kernel"));
    pack.addFileArg(revolution.namedLazyPath("disk_boot_owner"));
    const image_name = if (aws_x86) "detonation-aws.img" else if (cluster) "detonation-kv.img" else "detonation.img";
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
    if (cluster) {
        const options = b.addOptions();
        options.addOption(usize, "index", 8);
        const worker = nativeProgram(b, revolution, kernel, "ptah-worker", "src/native_service_entry.zig", imports, options);
        pack.addPrefixedFileArg("40:40:4=", worker);
        if (!aws_x86) {
            pack.addPrefixedFileArg("40:41:4=", worker);
            const http = nativeProgram(b, revolution, kernel, "hw-http", "src/network/http/hw_http.zig", &.{
                .{ .name = "rutineset", .module = revolution.module("rutineset") },
                .{ .name = "net_abi", .module = revolution.module("qemu_net_abi") },
                .{ .name = "http-service", .module = revolution.module("http-service") },
            }, null);
            pack.addPrefixedFileArg("42:42:0=", http);
        }
    } else inline for (services, 0..) |service, index| {
        const options = b.addOptions();
        options.addOption(usize, "index", index);
        const program = nativeProgram(b, revolution, kernel, service[0], "src/native_service_entry.zig", imports, options);
        pack.addPrefixedFileArg(b.fmt("{d}:{d}=", .{ service[1], service[2] }), program);
    }
    pack.addArg("--disk-driver");
    pack.addFileArg(revolution.namedLazyPath(if (aws_x86) "nvme_mcb" else "virtio_blk_mcb"));
    const install = b.addInstallFile(image, image_name);
    if (aws_x86) {
        const config_path = b.option([]const u8, "aws-node-config", "48-byte NODECFG.BIN for the AWS EBS-backed node image") orelse {
            b.step("aws-disk", "Build the x86_64 UEFI GPT Detonation disk with NVMe + ENA for AWS Nitro").dependOn(&b.addFail("aws-disk requires -Daws-node-config=/path/to/NODECFG.BIN").step);
            return;
        };
        const extract_esp = b.addSystemCommand(&.{"dd"});
        extract_esp.addPrefixedFileArg("if=", image);
        const esp = extract_esp.addPrefixedOutputFileArg("of=", "detonation-aws-esp.fat");
        extract_esp.addArgs(&.{ "bs=512", "skip=2048", "count=131072" });
        const inject_config = b.addSystemCommand(&.{ "mcopy", "-o", "-i" });
        inject_config.addFileArg(esp);
        inject_config.addFileArg(.{ .cwd_relative = config_path });
        inject_config.addArg("::/NODECFG.BIN");
        inject_config.step.dependOn(&extract_esp.step);
        const writeback_esp = b.addSystemCommand(&.{"dd"});
        writeback_esp.addPrefixedFileArg("if=", esp);
        writeback_esp.addPrefixedFileArg("of=", image);
        writeback_esp.addArgs(&.{ "bs=512", "seek=2048", "count=131072", "conv=notrunc" });
        writeback_esp.step.dependOn(&inject_config.step);
        install.step.dependOn(&writeback_esp.step);
        kernel.addAssemblyFile(b.addWriteFiles().add("efi_layout.S", ".global large_uefi_guest\n.set large_uefi_guest, 1\n"));
        pack.addArg("--network-driver");
        pack.addFileArg(revolution.namedLazyPath("ena_mcb"));
        pack.addArgs(&.{ "--data-mib", "0", "--heap-mib", "64" });
        b.step("aws-disk", "Build the x86_64 UEFI GPT Detonation disk with NVMe + ENA for AWS Nitro").dependOn(&install.step);
        return;
    }
    if (cluster) {
        pack.addArg("--network-driver");
        pack.addFileArg(revolution.namedLazyPath("virtio_net_mcb"));
        pack.addArgs(&.{ "--data-mib", "208", "--heap-mib", "64" });
        b.step("boot-kv-disk", "Build the Buddy disk template for the VSR KV cluster").dependOn(&install.step);
        return;
    }
    pack.addArg("--probe-storage");
    b.step("boot-disk", "Build the Detonation disk with separately packed services").dependOn(&install.step);

    const verify = b.addSystemCommand(&.{"python3"});
    verify.addFileArg(revolution.path("tools/qemu_boot_disk_test.py"));
    verify.addFileArg(image);
    verify.addArgs(&.{
        "--probe-storage",
        "--expect",
        "[microcore] RUTINESET IMAGE CHECK PASS",
        "--expect",
        "[microcore] BUDDY DISK BOOT PASS routines=8",
    });
    if (b.option([]const u8, "aavmf-firmware", "AArch64 UEFI firmware for the boot test")) |firmware| {
        verify.addArg("--firmware");
        verify.addFileArg(.{ .cwd_relative = firmware });
    }
    b.step("qemu-boot-disk-test", "Cold boot Detonation services from a Buddy disk").dependOn(&verify.step);
}

fn nativeProgram(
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
