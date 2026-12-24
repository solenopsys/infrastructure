const std = @import("std");
const native_block = @import("tools/native_block.zig");

const BaremetalArch = enum { aarch64, x86_64, riscv64 };

pub fn build(b: *std.Build) void {
    const abi = b.dependency("abi", .{}).module("revolution-abi");
    b.modules.put(b.allocator, "revolution-abi", abi) catch @panic("OOM");
    const buddy = b.dependency("buddy", .{});
    const sql = b.dependency("sql", .{});
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "microcore-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.addImport("revolution-abi", abi);
    b.installArtifact(exe);
    const run_exe = b.addRunArtifact(exe);
    const run_step = b.step("run", "Run the four-core host demonstration");
    run_step.dependOn(&run_exe.step);

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    tests.root_module.addImport("revolution-abi", abi);
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run Microcore host tests");
    test_step.dependOn(&run_tests.step);

    const tcp_test_ipc = b.createModule(.{ .root_source_file = b.path("src/ipc_abi.zig"), .target = target, .optimize = optimize });
    tcp_test_ipc.addImport("revolution-abi", abi);
    const host_mmu_module = b.createModule(.{
        .root_source_file = b.path("src/hal/mmu.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "revolution-abi", .module = abi },
        },
    });
    const mmu_tests = b.addTest(.{ .root_module = host_mmu_module });
    test_step.dependOn(&b.addRunArtifact(mmu_tests).step);

    const reactor_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/reactor.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    test_step.dependOn(&b.addRunArtifact(reactor_tests).step);

    const dma_ring_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/dma_ring.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    test_step.dependOn(&b.addRunArtifact(dma_ring_tests).step);

    const bench_reactor_mod = b.createModule(.{
        .root_source_file = b.path("src/bench_reactor.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "rutineset", .module = b.createModule(.{
                .root_source_file = b.path("src/rutineset.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "ipc_abi", .module = tcp_test_ipc },
                    .{ .name = "revolution-abi", .module = abi },
                    .{ .name = "mmu", .module = host_mmu_module },
                },
            }) },
            .{ .name = "revolution-abi", .module = abi },
        },
    });
    const bench_reactor_exe = b.addExecutable(.{
        .name = "bench-reactor",
        .root_module = bench_reactor_mod,
    });
    const bench_step = b.step("bench-reactor", "Benchmark native Revolution reactor GB/s throughput");
    bench_step.dependOn(&b.addRunArtifact(bench_reactor_exe).step);

    const rutineset_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/rutineset.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ipc_abi", .module = tcp_test_ipc },
            .{ .name = "revolution-abi", .module = abi },
            .{ .name = "mmu", .module = host_mmu_module },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(rutineset_tests).step);
    const tcp_test_net = b.createModule(.{ .root_source_file = b.path("src/net_abi.zig"), .target = target, .optimize = optimize });
    tcp_test_net.addImport("ipc_abi", tcp_test_ipc);
    const tcp_test_module = b.createModule(.{ .root_source_file = b.path("programs/tcp_stack.zig"), .target = target, .optimize = optimize });
    tcp_test_module.addImport("ipc_abi", tcp_test_ipc);
    tcp_test_module.addImport("net_abi", tcp_test_net);
    const tcp_tests = b.addTest(.{ .root_module = tcp_test_module });
    const run_tcp_tests = b.addRunArtifact(tcp_tests);
    test_step.dependOn(&run_tcp_tests.step);

    const baremetal_arch = b.option(BaremetalArch, "baremetal-arch", "Bare-metal target: aarch64, x86_64, or riscv64") orelse .aarch64;
    const device_config_path = b.option([]const u8, "device-config", "Zig config file defining MMIO discovery base, stride, and slot count") orelse switch (baremetal_arch) {
        .x86_64 => "platforms/qemu_x86_64.zig",
        .aarch64 => "platforms/qemu_aarch64.zig",
        .riscv64 => "platforms/qemu_aarch64.zig",
    };
    const allow_crypto = b.option(bool, "hardware-crypto", "Include runtime-selected AES and SHA acceleration") orelse true;
    const accelerated = allow_crypto and baremetal_arch != .riscv64;
    // Optional instructions must remain confined to the accelerated objects.
    const qemu_target = switch (baremetal_arch) {
        .aarch64 => b.resolveTargetQuery(.{
            .cpu_arch = .aarch64,
            .os_tag = .freestanding,
            .abi = .none,
            .cpu_model = .baseline,
            .cpu_features_add = std.Target.aarch64.featureSet(&.{.strict_align}),
        }),
        .x86_64 => b.resolveTargetQuery(.{
            .cpu_arch = .x86_64,
            .os_tag = .freestanding,
            .abi = .none,
            .cpu_model = .baseline,
        }),
        .riscv64 => b.resolveTargetQuery(.{
            .cpu_arch = .riscv64,
            .os_tag = .freestanding,
            .abi = .none,
            .cpu_model = .{ .explicit = &std.Target.riscv.cpu.sifive_u54 },
            .cpu_features_add = blk: {
                var features = std.Target.Cpu.Feature.Set.empty;
                features.addFeature(@intCast(@backingInt(std.Target.riscv.Feature.zicsr)));
                break :blk features;
            },
        }),
    };
    const device_config_module = b.createModule(.{
        .root_source_file = b.path(device_config_path),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const pci_module = b.createModule(.{
        .root_source_file = b.path("src/pci.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const pci_probe_enabled = b.option(bool, "pci-probe", "Boot the x86 kernel directly into the Q35 PCI discovery probe") orelse false;
    const kernel_opt: std.builtin.OptimizeMode = if (baremetal_arch == .x86_64) .ReleaseFast else .ReleaseSmall;
    const qemu_module = b.addModule("qemu_kernel", .{
        .root_source_file = b.path("src/baremetal.zig"),
        .target = qemu_target,
        .optimize = kernel_opt,
        .code_model = if (baremetal_arch == .riscv64) .medium else .default,
    });
    if (baremetal_arch == .x86_64) qemu_module.addImport("pci", pci_module);
    const crypto_options = b.addOptions();
    crypto_options.addOption(bool, "accelerated", accelerated);
    qemu_module.addOptions("crypto_options", crypto_options);
    const pci_probe_options = b.addOptions();
    pci_probe_options.addOption(bool, "enabled", pci_probe_enabled);
    qemu_module.addOptions("pci_probe_options", pci_probe_options);
    if (accelerated) {
        inline for (.{ "aes", "sha" }, 0..) |name, index| {
            const features = switch (baremetal_arch) {
                .x86_64 => if (index == 0) std.Target.x86.featureSet(&.{ .avx, .aes, .pclmul }) else std.Target.x86.featureSet(&.{ .avx2, .sha }),
                .aarch64 => if (index == 0) std.Target.aarch64.featureSet(&.{ .strict_align, .aes }) else std.Target.aarch64.featureSet(&.{ .strict_align, .sha2 }),
                .riscv64 => unreachable,
            };
            const cpu_target = b.resolveTargetQuery(.{
                .cpu_arch = qemu_target.result.cpu.arch,
                .os_tag = .freestanding,
                .abi = .none,
                .cpu_model = .baseline,
                .cpu_features_add = features,
            });
            qemu_module.addObject(b.addObject(.{
                .name = "rev_" ++ name,
                .root_module = b.createModule(.{ .root_source_file = b.path("src/hal/" ++ name ++ "_accel.zig"), .target = cpu_target, .optimize = kernel_opt }),
            }));
        }
    }
    const hal_module = b.createModule(.{
        .root_source_file = switch (baremetal_arch) {
            .aarch64 => b.path("src/hal/qemu_aarch64/hal.zig"),
            .x86_64 => b.path("src/hal/qemu_x86_64/hal.zig"),
            .riscv64 => b.path("src/hal/qemu_riscv64/hal.zig"),
        },
        .target = qemu_target,
        .optimize = kernel_opt,
    });
    const qemu_ipc_module = b.createModule(.{
        .root_source_file = b.path("src/ipc_abi.zig"),
    });
    qemu_ipc_module.addImport("revolution-abi", abi);
    qemu_module.addImport("revolution-abi", abi);
    const qemu_net_module = b.addModule("qemu_net_abi", .{
        .root_source_file = b.path("src/net_abi.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    qemu_net_module.addImport("ipc_abi", qemu_ipc_module);
    qemu_module.addImport("net_abi", qemu_net_module);
    qemu_module.addImport("ipc_abi", qemu_ipc_module);
    qemu_module.addImport("hal", hal_module);
    const qemu_mmu_module = b.createModule(.{
        .root_source_file = b.path("src/hal/mmu.zig"),
        .imports = &.{.{ .name = "revolution-abi", .module = abi }},
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    hal_module.addImport("mmu", qemu_mmu_module);
    if (baremetal_arch == .aarch64) {
        const stack_kib = b.option(u32, "qemu-boot-stack-kib", "AArch64 boot CPU stack size for QEMU (256, 512 or 1024 KiB)") orelse 512;
        if (stack_kib != 256 and stack_kib != 512 and stack_kib != 1024) @panic("qemu-boot-stack-kib must be 256, 512 or 1024");
        const stack_options = b.addOptions();
        stack_options.addOption(u32, "bytes", stack_kib * 1024);
        hal_module.addOptions("boot_stack_options", stack_options);
    }
    qemu_module.addImport("boot_rutines", b.createModule(.{
        .root_source_file = b.path("src/no_boot_rutines.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    }));
    const owner_runtime = b.addModule("rutineset", .{
        .root_source_file = b.path("src/rutineset.zig"),
        .imports = &.{
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
            .{ .name = "revolution-abi", .module = abi },
            .{ .name = "mmu", .module = qemu_mmu_module },
        },
    });
    const qemu_storage_module = b.addModule("qemu_storage_abi", .{
        .root_source_file = b.path("src/storage_abi.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    qemu_storage_module.addImport("ipc_abi", qemu_ipc_module);
    qemu_module.addImport("storage_abi", qemu_storage_module);
    if (baremetal_arch == .x86_64) {
        const qemu_nvme_module = b.createModule(.{
            .root_source_file = b.path("programs/drivers/storage/nvme.zig"),
            .target = qemu_target,
            .optimize = .ReleaseSmall,
        });
        qemu_nvme_module.addImport("revolution-abi", abi);
        qemu_nvme_module.addImport("storage_abi", qemu_storage_module);
        qemu_nvme_module.addImport("ipc_abi", qemu_ipc_module);
        qemu_nvme_module.addImport("pci", pci_module);
        qemu_module.addImport("nvme", qemu_nvme_module);
    }
    const disk_client = b.addModule("disk-client", .{
        .root_source_file = b.path("src/disk_client.zig"),
        .target = qemu_target,
        .imports = &.{
            .{ .name = "revolution-abi", .module = abi },
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
            .{ .name = "storage_abi", .module = qemu_storage_module },
        },
    });
    qemu_module.addImport("disk-client", disk_client);
    qemu_module.addImport("rutineset", owner_runtime);
    qemu_module.addImport("buddy-store", b.createModule(.{
        .root_source_file = buddy.path("src/store.zig"),
        .target = qemu_target,
        .optimize = kernel_opt,
    }));
    const sector_store = b.addModule("block-store", .{
        .root_source_file = buddy.path("src/revolution/sector_store.zig"),
        .imports = &.{.{ .name = "revolution-abi", .module = abi }},
    });
    qemu_module.addImport("block-store", sector_store);
    const qemu_sql_abi_module = b.createModule(.{
        .root_source_file = sql.path("common/abi.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const qemu_sql_runtime_module = b.createModule(.{
        .root_source_file = sql.path("common/runtime.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    qemu_sql_runtime_module.addImport("ipc_abi", qemu_ipc_module);
    qemu_sql_runtime_module.addImport("sql_abi", qemu_sql_abi_module);
    qemu_sql_runtime_module.addImport("storage_abi", qemu_storage_module);
    qemu_module.addImport("sql_abi", qemu_sql_abi_module);
    qemu_module.addImport("sql_runtime", qemu_sql_runtime_module);
    qemu_module.addAssemblyFile(switch (baremetal_arch) {
        .aarch64 => b.path("src/hal/qemu_aarch64/boot.S"),
        .x86_64 => b.path("src/hal/qemu_x86_64/boot.S"),
        .riscv64 => b.path("src/hal/qemu_riscv64/boot.S"),
    });
    const qemu_kernel = b.addExecutable(.{
        .name = "microcore-qemu",
        .root_module = qemu_module,
    });
    qemu_kernel.setLinkerScript(switch (baremetal_arch) {
        .aarch64 => b.path("src/hal/qemu_aarch64/linker.ld"),
        .x86_64 => b.path("src/hal/qemu_x86_64/linker.ld"),
        .riscv64 => b.path("src/hal/qemu_riscv64/linker.ld"),
    });
    qemu_kernel.entry = .disabled;
    b.addNamedLazyPath("qemu_kernel", qemu_kernel.getEmittedBin());
    const kernel_step = b.step("kernel", "Compile the selected bare-metal Microcore kernel without starting QEMU");
    kernel_step.dependOn(&qemu_kernel.step);

    const reloc_target = switch (baremetal_arch) {
        .aarch64 => b.resolveTargetQuery(.{
            .cpu_arch = .aarch64,
            .os_tag = .linux,
            .abi = .gnu,
            .cpu_model = .baseline,
            .cpu_features_add = blk: {
                var features = std.Target.Cpu.Feature.Set.empty;
                features.addFeature(@intCast(@backingInt(std.Target.aarch64.Feature.strict_align)));
                break :blk features;
            },
        }),
        .x86_64 => b.resolveTargetQuery(.{
            .cpu_arch = .x86_64,
            .os_tag = .linux,
            .abi = .gnu,
        }),
        .riscv64 => b.resolveTargetQuery(.{
            .cpu_arch = .riscv64,
            .os_tag = .linux,
            .abi = .gnu,
            .cpu_model = .{ .explicit = &std.Target.riscv.cpu.sifive_u54 },
            .cpu_features_add = blk: {
                var features = std.Target.Cpu.Feature.Set.empty;
                features.addFeature(@intCast(@backingInt(std.Target.riscv.Feature.zicsr)));
                break :blk features;
            },
        }),
    };
    const reloc_module = b.createModule(.{
        .root_source_file = b.path("programs/relocation_probe.zig"),
        .target = reloc_target,
        .optimize = .ReleaseSmall,
        .pic = true,
        .single_threaded = true,
    });
    const reloc_elf = b.addLibrary(.{
        .name = "mcb2-relocation-probe",
        .root_module = reloc_module,
        .linkage = .dynamic,
    });
    reloc_elf.setLinkerScript(b.path("tools/relocation_probe.ld"));
    const pack_reloc_probe = b.addSystemCommand(&.{"python3"});
    pack_reloc_probe.addFileArg(b.path("tools/pack_mcb.py"));
    pack_reloc_probe.addFileArg(reloc_elf.getEmittedBin());
    const reloc_probe = pack_reloc_probe.addOutputFileArg("relocation-probe.mcb");

    const hw_block = native_block.add(b, .{
        .name = "hw",
        .source = b.path("programs/hw.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    b.addNamedLazyPath("hw_mcb", hw_block);
    const install_hw_block = b.addInstallFile(hw_block, "blocks/hw.mcb");
    const hw_block_step = b.step("hw-block", "Compile and package hw as a Microcore native block");
    hw_block_step.dependOn(&install_hw_block.step);

    const converged_ui_block = native_block.add(b, .{
        .name = "converged-ui-probe",
        .source = b.path("programs/converged_ui_probe.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_converged_ui_block = b.addInstallFile(converged_ui_block, "blocks/converged-ui-probe.mcb");
    b.step("converged-ui-block", "Compile and package the Converged VirtIO-GPU 2-button UI probe as an MCB").dependOn(&install_converged_ui_block.step);

    const virtio_driver_block = native_block.add(b, .{
        .name = "virtio-net",
        .source = b.path("programs/drivers/network/virtio_net.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
        .imports = &.{.{ .name = "device_config", .module = device_config_module }},
    });
    b.addNamedLazyPath("virtio_net_mcb", virtio_driver_block);
    const install_virtio_driver = b.addInstallFile(virtio_driver_block, "blocks/virtio-net.mcb");
    const pingpong_block = native_block.add(b, .{
        .name = "pingpong",
        .source = b.path("programs/pingpong.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_pingpong = b.addInstallFile(pingpong_block, "blocks/pingpong.mcb");
    const tcp_stack_block = native_block.add(b, .{
        .name = "tcp-stack",
        .source = b.path("programs/tcp_stack.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_tcp_stack = b.addInstallFile(tcp_stack_block, "blocks/tcp-stack.mcb");
    _ = b.addModule("tcp-service", .{
        .root_source_file = b.path("programs/tcp_stack.zig"),
        .imports = &.{
            .{ .name = "net_abi", .module = qemu_net_module },
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
        },
    });
    const http_service = b.addModule("http-service", .{
        .root_source_file = b.path("src/http_service.zig"),
        .imports = &.{
            .{ .name = "net_abi", .module = qemu_net_module },
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
        },
    });
    const http_server_block = native_block.add(b, .{
        .name = "http-server",
        .source = b.path("programs/http_server.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
        .imports = &.{
            .{ .name = "http-service", .module = http_service },
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
            .{ .name = "net_abi", .module = qemu_net_module },
        },
    });
    const install_http_server = b.addInstallFile(http_server_block, "blocks/http-server.mcb");
    const router_block = native_block.add(b, .{
        .name = "message-router",
        .source = b.path("programs/message_router.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_router = b.addInstallFile(router_block, "blocks/message-router.mcb");
    const router_block_step = b.step("router-block", "Build the zero-copy program message router block");
    router_block_step.dependOn(&install_router.step);
    const zrun_http_handler_block = native_block.add(b, .{
        .name = "zrun-http-handler",
        .source = b.path("programs/zrun_http_handler.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_zrun_http_handler = b.addInstallFile(zrun_http_handler_block, "blocks/zrun-http-handler.mcb");
    var install_ena_driver: ?*std.Build.Step = null;
    if (baremetal_arch == .x86_64) {
        const ena_driver_block = native_block.add(b, .{
            .name = "ena",
            .source = b.path("programs/drivers/network/ena.zig"),
            .target = qemu_target,
            .optimize = .ReleaseSmall,
            .imports = &.{.{ .name = "pci", .module = pci_module }},
        });
        b.addNamedLazyPath("ena_mcb", ena_driver_block);
        const install = b.addInstallFile(ena_driver_block, "blocks/ena.mcb");
        install_ena_driver = &install.step;
    }
    const network_blocks_step = b.step("network-blocks", "Build native virtio-net, UDP, TCP, and HTTP blocks");
    network_blocks_step.dependOn(&install_virtio_driver.step);
    if (install_ena_driver) |step| network_blocks_step.dependOn(step);
    network_blocks_step.dependOn(&install_pingpong.step);
    network_blocks_step.dependOn(&install_tcp_stack.step);
    network_blocks_step.dependOn(&install_http_server.step);
    network_blocks_step.dependOn(&install_router.step);
    network_blocks_step.dependOn(&install_zrun_http_handler.step);

    const qemu_args: []const []const u8 = switch (baremetal_arch) {
        .aarch64 => &.{
            "qemu-system-aarch64", "-machine", "virt,gic-version=2", "-cpu",  "cortex-a53",
            "-smp",                "4",        "-m",                 "256M",  "-nographic",
            "-monitor",            "none",     "-serial",            "stdio",
        },
        .x86_64 => &.{
            "qemu-system-x86_64", "-machine", "microvm",    "-accel", "kvm",        "-cpu",     "host",
            "-smp",               "1",        "-m",         "256M",   "-nographic", "-monitor", "none",
            "-serial",            "stdio",    "-no-reboot",
        },
        .riscv64 => &.{
            "qemu-system-riscv64", "-machine", "virt",       "-cpu",     "sifive-u54", "-smp",    "4",
            "-m",                  "256M",     "-nographic", "-monitor", "none",       "-serial", "stdio",
            "-no-reboot",
        },
    };
    const hw_address_0 = switch (baremetal_arch) {
        .aarch64 => "0x41000000",
        .x86_64 => "0x02000000",
        .riscv64 => "0x82000000",
    };
    const hw_address_1 = switch (baremetal_arch) {
        .aarch64 => "0x42000000",
        .x86_64 => "0x03000000",
        .riscv64 => "0x83000000",
    };
    const run_qemu = b.addSystemCommand(qemu_args);
    run_qemu.addArg("-device");
    run_qemu.addFileArg2(hw_block, .{
        .prefix = "loader,file=",
        .suffix = b.fmt(",addr={s},force-raw=on", .{hw_address_0}),
    });
    run_qemu.addArg("-device");
    run_qemu.addFileArg2(hw_block, .{
        .prefix = "loader,file=",
        .suffix = b.fmt(",addr={s},force-raw=on", .{hw_address_1}),
    });
    run_qemu.addArg("-kernel");
    run_qemu.addFileArg(qemu_kernel.getEmittedBin());
    const qemu_step = b.step("qemu", "Boot the selected bare-metal Microcore target in QEMU");
    qemu_step.dependOn(&run_qemu.step);

    const verify_qemu = b.addSystemCommand(qemu_args);
    verify_qemu.addArg("-device");
    verify_qemu.addFileArg2(hw_block, .{
        .prefix = "loader,file=",
        .suffix = b.fmt(",addr={s},force-raw=on", .{hw_address_0}),
    });
    verify_qemu.addArg("-device");
    verify_qemu.addFileArg2(hw_block, .{
        .prefix = "loader,file=",
        .suffix = b.fmt(",addr={s},force-raw=on", .{hw_address_1}),
    });
    verify_qemu.addArg("-kernel");
    verify_qemu.addFileArg(qemu_kernel.getEmittedBin());
    if (baremetal_arch == .aarch64) {
        verify_qemu.expectStdOutMatch("EL0 MAP READ WRITE REVOKE PASS");
        verify_qemu.expectStdOutMatch("EL0 ISOLATION SUITE PASS");
        verify_qemu.expectStdOutMatch("OWNER INTERCORE PASS 256");
    }
    verify_qemu.expectStdOutMatch("Hello from native hw!");
    verify_qemu.expectStdOutMatch("QEMU MVP PASS requests=1000 handlers=sum,checksum,copy");
    verify_qemu.expectStdOutMatch("NATIVE PROGRAM PASS memory=64");
    const qemu_test_step = b.step("qemu-test", "Build and verify the selected multi-core QEMU target");
    qemu_test_step.dependOn(&verify_qemu.step);

    if (baremetal_arch == .aarch64) {
        const qemu_zrun_test = b.addSystemCommand(&.{ "python3", "tools/qemu_zrun_test.py" });
        qemu_zrun_test.addFileArg(qemu_kernel.getEmittedBin());
        qemu_zrun_test.addFileArg(hw_block);
        qemu_zrun_test.addFileArg(reloc_probe);
        const qemu_zrun_test_step = b.step("qemu-zrun-test", "Compile hw.js to zRun bytecode and execute it in the Microcore VM block");
        qemu_zrun_test_step.dependOn(&qemu_zrun_test.step);
    }

    if (baremetal_arch == .aarch64) {
        const qemu_net_test = b.addSystemCommand(&.{ "python3", "tools/qemu_net_test.py" });
        qemu_net_test.addFileArg(qemu_kernel.getEmittedBin());
        qemu_net_test.addFileArg(hw_block);
        qemu_net_test.addFileArg(virtio_driver_block);
        qemu_net_test.addFileArg(pingpong_block);
        const qemu_net_test_step = b.step("qemu-net-test", "Run a UDP echo round trip through the QEMU virtio-net driver");
        qemu_net_test_step.dependOn(&qemu_net_test.step);

        const mesh_test = b.addSystemCommand(&.{ "python3", "tools/qemu_mesh_test.py" });
        mesh_test.addFileArg(qemu_kernel.getEmittedBin());
        mesh_test.addFileArg(hw_block);
        mesh_test.addFileArg(virtio_driver_block);
        mesh_test.addFileArg(pingpong_block);
        b.step("qemu-mesh-test", "Verify UDP among three Revolution guests").dependOn(&mesh_test.step);
    }

    const static_http_probe = native_block.add(b, .{
        .name = "http-static-probe",
        .source = b.path("tools/http_static_probe.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const static_http_backend = baremetal_arch != .aarch64;
    const qemu_http_test_args: []const []const u8 = if (static_http_backend)
        &.{ "python3", "tools/qemu_http_test.py", "--static", b.fmt("--arch={s}", .{@tagName(baremetal_arch)}) }
    else
        &.{ "python3", "tools/qemu_http_test.py" };
    const qemu_http_test = b.addSystemCommand(qemu_http_test_args);
    qemu_http_test.addFileArg(qemu_kernel.getEmittedBin());
    qemu_http_test.addFileArg(hw_block);
    qemu_http_test.addFileArg(virtio_driver_block);
    qemu_http_test.addFileArg(tcp_stack_block);
    qemu_http_test.addFileArg(http_server_block);
    qemu_http_test.addFileArg(router_block);
    qemu_http_test.addFileArg(if (static_http_backend) static_http_probe else zrun_http_handler_block);
    const qemu_http_test_step = b.step("qemu-http-test", "Run an HTTP request through separate TCP and HTTP microprograms");
    qemu_http_test_step.dependOn(&qemu_http_test.step);

    const large_http_probe = native_block.add(b, .{
        .name = "http-large-probe",
        .source = b.path("tools/http_large_probe.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const qemu_large_test = b.addSystemCommand(&.{ "python3", "tools/qemu_http_test.py", "--large", b.fmt("--arch={s}", .{@tagName(baremetal_arch)}) });
    qemu_large_test.addFileArg(qemu_kernel.getEmittedBin());
    qemu_large_test.addFileArg(hw_block);
    qemu_large_test.addFileArg(virtio_driver_block);
    qemu_large_test.addFileArg(tcp_stack_block);
    qemu_large_test.addFileArg(http_server_block);
    qemu_large_test.addFileArg(router_block);
    qemu_large_test.addFileArg(large_http_probe);
    const large_test_step = b.step("qemu-http-large-test", "Check concurrent 1 MiB HTTP responses and interrupted sends");
    large_test_step.dependOn(&qemu_large_test.step);

    if (baremetal_arch == .x86_64) {
        const http_bench_concurrency = b.option(u32, "http-bench-concurrency", "Concurrent HTTP clients in qemu-http-bench") orelse 8;
        const http_bench = b.addSystemCommand(&.{ "python3", "tools/qemu_http_test.py", "--bench", "--static", "--arch=x86_64", "--requests=5000", b.fmt("--concurrency={d}", .{http_bench_concurrency}) });
        http_bench.addFileArg(qemu_kernel.getEmittedBin());
        http_bench.addFileArg(hw_block);
        http_bench.addFileArg(virtio_driver_block);
        http_bench.addFileArg(tcp_stack_block);
        http_bench.addFileArg(http_server_block);
        http_bench.addFileArg(router_block);
        http_bench.addFileArg(static_http_probe);
        const http_bench_step = b.step("qemu-http-bench", "Measure small HTTP responses on x86_64 KVM with concurrent clients");
        http_bench_step.dependOn(&http_bench.step);
    }

    const run_http_args: []const []const u8 = if (static_http_backend)
        &.{ "python3", "tools/qemu_http_test.py", "--serve", "--static", b.fmt("--arch={s}", .{@tagName(baremetal_arch)}) }
    else
        &.{ "python3", "tools/qemu_http_test.py", "--serve" };
    const run_http = b.addSystemCommand(run_http_args);
    run_http.addFileArg(qemu_kernel.getEmittedBin());
    run_http.addFileArg(hw_block);
    run_http.addFileArg(virtio_driver_block);
    run_http.addFileArg(tcp_stack_block);
    run_http.addFileArg(http_server_block);
    run_http.addFileArg(router_block);
    run_http.addFileArg(if (static_http_backend) static_http_probe else zrun_http_handler_block);
    const qemu_http_step = b.step("qemu-http", "Boot the HTTP server and forward localhost:18080 to guest port 80");
    qemu_http_step.dependOn(&run_http.step);

    const qemu_dma_ring_module = b.createModule(.{
        .root_source_file = b.path("src/dma_ring.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    if (baremetal_arch == .x86_64 and pci_probe_enabled) {
        const pci_probe = b.addSystemCommand(&.{"python3"});
        pci_probe.addFileArg(b.path("tools/qemu_pci_probe.py"));
        pci_probe.addFileArg(qemu_kernel.getEmittedBin());
        b.step("qemu-pci-probe", "Boot Q35 with emulated NVMe and PCIe NIC and enumerate their PCI IDs/BARs").dependOn(&pci_probe.step);
    }
    const virtio_blk_driver_block = native_block.add(b, .{
        .name = "virtio-blk",
        .source = b.path("programs/drivers/storage/virtio_blk.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
        .imports = &.{
            .{ .name = "dma_ring", .module = qemu_dma_ring_module },
            .{ .name = "device_config", .module = device_config_module },
        },
    });
    b.addNamedLazyPath("virtio_blk_mcb", virtio_blk_driver_block);
    if (baremetal_arch == .aarch64) {
        addDiskBoot(b, qemu_target, qemu_kernel.getEmittedBin(), hw_block, virtio_blk_driver_block);
    }
    const install_virtio_blk = b.addInstallFile(virtio_blk_driver_block, "blocks/virtio-blk.mcb");
    var install_nvme: ?*std.Build.Step = null;
    if (baremetal_arch == .x86_64) {
        const nvme_driver_block = native_block.add(b, .{
            .name = "nvme",
            .source = b.path("programs/drivers/storage/nvme.zig"),
            .target = qemu_target,
            .optimize = .ReleaseSmall,
            .imports = &.{.{ .name = "pci", .module = pci_module }},
        });
        b.addNamedLazyPath("nvme_mcb", nvme_driver_block);
        addDiskBoot(b, qemu_target, qemu_kernel.getEmittedBin(), hw_block, nvme_driver_block);
        const install = b.addInstallFile(nvme_driver_block, "blocks/nvme.mcb");
        install_nvme = &install.step;
    }
    const disk_reader_block = native_block.add(b, .{
        .name = "disk-read-probe",
        .source = b.path("programs/disk_read_probe.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_disk_reader = b.addInstallFile(disk_reader_block, "blocks/disk-read-probe.mcb");
    const storage_test_abi = b.createModule(.{ .root_source_file = b.path("src/storage_abi.zig"), .target = target, .optimize = optimize });
    storage_test_abi.addImport("ipc_abi", tcp_test_ipc);
    const buddy_memory_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = buddy.path("src/revolution/memory.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ipc_abi", .module = tcp_test_ipc },
            .{ .name = "storage_abi", .module = storage_test_abi },
            .{ .name = "revolution-abi", .module = abi },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(buddy_memory_tests).step);

    const buddy_memory_block = native_block.add(b, .{
        .name = "buddy-memory",
        .source = buddy.path("src/revolution/memory.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_buddy_memory = b.addInstallFile(buddy_memory_block, "blocks/buddy-memory.mcb");
    const buddy_store_block = native_block.add(b, .{
        .name = "buddy-store",
        .source = buddy.path("src/revolution/store_probe.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const install_buddy_store = b.addInstallFile(buddy_store_block, "blocks/buddy-store.mcb");
    const storage_blocks_step = b.step("storage-blocks", "Build storage driver, disk probe, and BuddyBlocks RAM programs");
    storage_blocks_step.dependOn(&install_virtio_blk.step);
    if (install_nvme) |step| storage_blocks_step.dependOn(step);
    storage_blocks_step.dependOn(&install_disk_reader.step);
    storage_blocks_step.dependOn(&install_buddy_memory.step);
    storage_blocks_step.dependOn(&install_buddy_store.step);

    const sql_config_options = b.addOptions();
    sql_config_options.addOption(bool, "sqlite_debug", false);
    sql_config_options.addOption(bool, "sqlite_test", false);
    const sql_abi_module = b.createModule(.{
        .root_source_file = sql.path("common/abi.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    const sql_client_module = b.createModule(.{
        .root_source_file = sql.path("common/client.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    sql_client_module.addImport("ipc_abi", qemu_ipc_module);
    sql_client_module.addImport("sql_abi", sql_abi_module);
    const sql_runtime_module = b.createModule(.{
        .root_source_file = sql.path("common/runtime.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    sql_runtime_module.addImport("ipc_abi", qemu_ipc_module);
    sql_runtime_module.addImport("sql_abi", sql_abi_module);
    sql_runtime_module.addImport("storage_abi", qemu_storage_module);
    const sql_frontend_block = native_block.add(b, .{
        .name = "sql-lexer",
        .source = sql.path("frontend/entry.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
        .imports = &.{
            .{ .name = "config", .module = sql_config_options.createModule() },
            .{ .name = "sql_abi", .module = sql_abi_module },
            .{ .name = "sql_runtime", .module = sql_runtime_module },
            .{ .name = "sql_client", .module = sql_client_module },
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
            .{ .name = "storage_abi", .module = qemu_storage_module },
        },
    });
    const install_sql_frontend = b.addInstallFile(sql_frontend_block, "blocks/sql-lexer.mcb");
    const sql_pages_block = native_block.add(b, .{
        .name = "sql-pages",
        .source = sql.path("pages/entry.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
        .imports = &.{
            .{ .name = "sql_abi", .module = sql_abi_module },
            .{ .name = "sql_runtime", .module = sql_runtime_module },
            .{ .name = "ipc_abi", .module = qemu_ipc_module },
            .{ .name = "storage_abi", .module = qemu_storage_module },
        },
    });
    const install_sql_pages = b.addInstallFile(sql_pages_block, "blocks/sql-pages.mcb");
    const sql_blocks_step = b.step("sql-blocks", "Build the SQL lexer and page-service MCBs");
    sql_blocks_step.dependOn(&install_sql_frontend.step);
    sql_blocks_step.dependOn(&install_sql_pages.step);

    const sql_demo_ipc = b.createModule(.{ .root_source_file = b.path("src/ipc_abi.zig"), .target = target, .optimize = optimize });
    sql_demo_ipc.addImport("revolution-abi", abi);
    const sql_demo_abi = b.createModule(.{ .root_source_file = sql.path("common/abi.zig"), .target = target, .optimize = optimize });
    const sql_demo_storage = b.createModule(.{ .root_source_file = b.path("src/storage_abi.zig"), .target = target, .optimize = optimize });
    sql_demo_storage.addImport("ipc_abi", sql_demo_ipc);
    const sql_demo_runtime = b.createModule(.{ .root_source_file = sql.path("common/runtime.zig"), .target = target, .optimize = optimize });
    sql_demo_runtime.addImport("ipc_abi", sql_demo_ipc);
    sql_demo_runtime.addImport("sql_abi", sql_demo_abi);
    sql_demo_runtime.addImport("storage_abi", sql_demo_storage);
    const sql_demo_config = b.addOptions();
    sql_demo_config.addOption(bool, "sqlite_debug", false);
    sql_demo_config.addOption(bool, "sqlite_test", false);
    const sql_demo_client = b.createModule(.{ .root_source_file = sql.path("common/client.zig"), .target = target, .optimize = optimize });
    sql_demo_client.addImport("ipc_abi", sql_demo_ipc);
    sql_demo_client.addImport("sql_abi", sql_demo_abi);
    const sql_demo_frontend = b.createModule(.{ .root_source_file = sql.path("frontend/entry.zig"), .target = target, .optimize = optimize });
    sql_demo_frontend.addImport("ipc_abi", sql_demo_ipc);
    sql_demo_frontend.addImport("sql_abi", sql_demo_abi);
    sql_demo_frontend.addImport("sql_runtime", sql_demo_runtime);
    sql_demo_frontend.addImport("sql_client", sql_demo_client);
    sql_demo_frontend.addImport("config", sql_demo_config.createModule());
    const sql_demo_module = b.createModule(.{ .root_source_file = sql.path("ipc_demo.zig"), .target = target, .optimize = optimize });
    sql_demo_module.addImport("ipc_abi", sql_demo_ipc);
    sql_demo_module.addImport("sql_abi", sql_demo_abi);
    sql_demo_module.addImport("sql_runtime", sql_demo_runtime);
    sql_demo_module.addImport("sql_frontend", sql_demo_frontend);
    sql_demo_module.addImport("sql_client", sql_demo_client);
    sql_demo_module.addImport("storage_abi", sql_demo_storage);
    const sql_demo = b.addExecutable(.{ .name = "sql-ipc-demo", .root_module = sql_demo_module });
    const run_sql_demo = b.addRunArtifact(sql_demo);
    const sql_demo_step = b.step("sql-ipc-demo", "Run SQL tokenizer request through Microcore IPC and return its RAM block");
    sql_demo_step.dependOn(&run_sql_demo.step);

    // Run the vendored SQLite amalgamation with one thread and SQLite's
    // In-memory database plus explicit 4 KiB page transfer. This monolithic
    // SQL-engine smoke test exercises parser, planner, VM, B-tree and serializer.
    const sql_engine_module = b.createModule(.{
        .root_source_file = sql.path("monolithic/smoke.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    sql_engine_module.addIncludePath(sql.path("vendor/amalg"));
    sql_engine_module.addCSourceFile(.{
        .file = sql.path("vendor/amalg/sqlite3.c"),
        .flags = &.{ "-DSQLITE_THREADSAFE=0", "-DSQLITE_OS_OTHER=1", "-DSQLITE_OMIT_LOAD_EXTENSION", "-DSQLITE_DQS=0" },
    });
    sql_engine_module.addCSourceFile(.{ .file = sql.path("monolithic/os_mem_vfs.c") });
    const sql_engine_smoke = b.addExecutable(.{ .name = "sql-engine-smoke", .root_module = sql_engine_module });
    const run_sql_engine_smoke = b.addRunArtifact(sql_engine_smoke);
    const sql_engine_smoke_step = b.step("sql-engine-smoke", "Run CREATE/INSERT/SELECT and serialize/reload using the one-thread SQLite engine");
    sql_engine_smoke_step.dependOn(&run_sql_engine_smoke.step);

    const qemu_sql_engine_module = b.createModule(.{
        .root_source_file = sql.path("monolithic/qemu_entry.zig"),
        // SQLite's static VFS/function tables contain absolute pointers.
        // Package this as ET_DYN so pack_mcb emits the MCB2 relocations the
        // block loader applies at its actual load address.
        .target = reloc_target,
        .optimize = .ReleaseSmall,
        .pic = true,
        .stack_check = false,
        .single_threaded = true,
    });
    const qemu_sql_engine_abi = b.createModule(.{
        .root_source_file = sql.path("monolithic/abi.zig"),
        .target = qemu_target,
        .optimize = .ReleaseSmall,
    });
    qemu_sql_engine_module.addImport("abi", qemu_sql_engine_abi);
    qemu_module.addImport("sql_engine_abi", qemu_sql_engine_abi);
    qemu_sql_engine_module.addIncludePath(sql.path("monolithic/freestanding_include"));
    qemu_sql_engine_module.addIncludePath(sql.path("vendor/amalg"));
    qemu_sql_engine_module.addCSourceFile(.{
        .file = sql.path("vendor/amalg/sqlite3.c"),
        .flags = &.{ "-DSQLITE_THREADSAFE=0", "-DSQLITE_OS_OTHER=1", "-DSQLITE_OMIT_LOAD_EXTENSION", "-DSQLITE_OMIT_DATETIME_FUNCS", "-DSQLITE_DQS=0", "-DNDEBUG", "-fvisibility=hidden" },
    });
    qemu_sql_engine_module.addCSourceFile(.{ .file = sql.path("monolithic/os_mem_vfs.c") });
    const qemu_sql_engine_elf = b.addLibrary(.{ .name = "sql-engine", .root_module = qemu_sql_engine_module, .linkage = .dynamic });
    qemu_sql_engine_elf.setLinkerScript(b.path("tools/relocation_probe.ld"));
    const pack_qemu_sql_engine = b.addSystemCommand(&.{"python3"});
    pack_qemu_sql_engine.addFileArg(b.path("tools/pack_mcb.py"));
    pack_qemu_sql_engine.addFileArg(qemu_sql_engine_elf.getEmittedBin());
    const qemu_sql_engine_block = pack_qemu_sql_engine.addOutputFileArg("sql-engine.mcb");
    const install_qemu_sql_engine = b.addInstallFile(qemu_sql_engine_block, "blocks/sql-engine.mcb");
    const sql_engine_mcb_step = b.step("sql-engine-mcb", "Build the one-thread SQLite engine as a freestanding Microcore block");
    sql_engine_mcb_step.dependOn(&install_qemu_sql_engine.step);

    if (baremetal_arch == .aarch64) {
        const qemu_sql_pages_test = b.addSystemCommand(&.{ "python3", "tools/qemu_sql_pages_test.py" });
        qemu_sql_pages_test.addFileArg(qemu_kernel.getEmittedBin());
        qemu_sql_pages_test.addFileArg(hw_block);
        qemu_sql_pages_test.addFileArg(virtio_blk_driver_block);
        qemu_sql_pages_test.addFileArg(buddy_memory_block);
        qemu_sql_pages_test.addFileArg(sql_pages_block);
        qemu_sql_pages_test.addFileArg(router_block);
        qemu_sql_pages_test.addFileArg(qemu_sql_engine_block);
        const qemu_sql_pages_test_step = b.step("qemu-sql-pages-test", "Read, dirty, flush, and verify a 4 KiB SQL page through Microcore services");
        qemu_sql_pages_test_step.dependOn(&qemu_sql_pages_test.step);

        const qemu_sql_test = b.addSystemCommand(&.{ "python3", "tools/qemu_sql_test.py" });
        qemu_sql_test.addFileArg(qemu_kernel.getEmittedBin());
        qemu_sql_test.addFileArg(hw_block);
        qemu_sql_test.addFileArg(sql_frontend_block);
        qemu_sql_test.addFileArg(router_block);
        const qemu_sql_test_step = b.step("qemu-sql-test", "Run the SQL frontend MCB through Microcore IPC in QEMU");
        qemu_sql_test_step.dependOn(&qemu_sql_test.step);

        const qemu_disk_test = b.addSystemCommand(&.{ "python3", "tools/qemu_disk_test.py" });
        qemu_disk_test.addFileArg(qemu_kernel.getEmittedBin());
        qemu_disk_test.addFileArg(hw_block);
        qemu_disk_test.addFileArg(virtio_blk_driver_block);
        qemu_disk_test.addFileArg(disk_reader_block);
        qemu_disk_test.addFileArg(buddy_memory_block);
        qemu_disk_test.addFileArg(buddy_store_block);
        qemu_disk_test.addFileArg(router_block);
        const qemu_disk_test_step = b.step("qemu-disk-test", "Exercise BuddyBlocks allocation and routed virtio-blk write, flush, and read");
        qemu_disk_test_step.dependOn(&qemu_disk_test.step);

        const qemu_ui_test = b.addSystemCommand(&.{ "python3", "tools/qemu_ui_test.py" });
        qemu_ui_test.addFileArg(qemu_kernel.getEmittedBin());
        qemu_ui_test.addFileArg(converged_ui_block);
        const qemu_ui_test_step = b.step("qemu-ui-test", "Boot Revolution OS in QEMU with virtio-gpu and render a 2-button Converged UI");
        qemu_ui_test_step.dependOn(&qemu_ui_test.step);
    }
}

fn addDiskBoot(b: *std.Build, target: std.Build.ResolvedTarget, kernel: std.Build.LazyPath, hw: std.Build.LazyPath, disk_driver: std.Build.LazyPath) void {
    const buddy = b.dependency("buddy", .{});
    const host = b.graph.host;
    const writer = b.addLibrary(.{
        .name = "boot_buddy",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = buddy.path("src/c_api.zig"),
            .target = host,
            .optimize = .ReleaseSafe,
            .link_libc = true,
        }),
    });
    const efi_target = b.resolveTargetQuery(.{ .cpu_arch = target.result.cpu.arch, .os_tag = .uefi });
    const efi = b.addExecutable(.{
        .name = "revolution-boot",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/efi_boot.zig"),
            .target = efi_target,
            .optimize = .ReleaseSmall,
            .imports = &.{
                .{ .name = "disk_boot_abi", .module = b.createModule(.{ .root_source_file = b.path("src/disk_boot_abi.zig"), .imports = &.{.{ .name = "revolution-abi", .module = b.modules.get("revolution-abi").? }} }) },
                .{ .name = "buddy_format", .module = b.createModule(.{ .root_source_file = buddy.path("src/format.zig") }) },
            },
        }),
    });
    b.addNamedLazyPath("disk_boot_efi", efi.getEmittedBin());
    b.addNamedLazyPath("disk_boot_writer", writer.getEmittedBin());
    const owner = native_block.add(b, .{
        .name = "disk-owner",
        .source = b.path("programs/disk_owner.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
        .imports = &.{
            .{ .name = "disk_boot_abi", .module = b.createModule(.{ .root_source_file = b.path("src/disk_boot_abi.zig"), .imports = &.{.{ .name = "revolution-abi", .module = b.modules.get("revolution-abi").? }} }) },
            .{ .name = "rutineset", .module = b.modules.get("rutineset").? },
            .{ .name = "ipc_abi", .module = b.modules.get("rutineset").?.import_table.get("ipc_abi").? },
        },
    });
    b.addNamedLazyPath("disk_boot_owner", owner);
    const probe = native_block.add(b, .{
        .name = "disk-boot-probe",
        .source = b.path("programs/disk_boot_probe.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
    });
    const pack = b.addSystemCommand(&.{"python3"});
    pack.addFileArg(b.path("tools/make_boot_disk.py"));
    pack.addFileArg(writer.getEmittedBin());
    pack.addFileArg(efi.getEmittedBin());
    pack.addFileArg(kernel);
    pack.addFileArg(owner);
    const disk = pack.addOutputFileArg("revolution.img");
    pack.addFileArg(hw);
    pack.addFileArg(probe);
    var test_disk = disk;
    if (target.result.cpu.arch == .x86_64) {
        pack.addArg("--disk-driver");
        pack.addFileArg(disk_driver);
        pack.addArgs(&.{ "--data-mib", "0" });

        // Keep the normal AMI boot image immutable at startup. The destructive
        // storage persistence probe belongs only in the disposable QEMU image.
        const pack_test = b.addSystemCommand(&.{"python3"});
        pack_test.addFileArg(b.path("tools/make_boot_disk.py"));
        pack_test.addFileArg(writer.getEmittedBin());
        pack_test.addFileArg(efi.getEmittedBin());
        pack_test.addFileArg(kernel);
        pack_test.addFileArg(owner);
        test_disk = pack_test.addOutputFileArg("revolution-qemu-storage-test.img");
        pack_test.addFileArg(hw);
        pack_test.addFileArg(probe);
        pack_test.addArg("--disk-driver");
        pack_test.addFileArg(disk_driver);
        pack_test.addArg("--probe-storage");
        pack_test.addArgs(&.{ "--data-mib", "0" });
    }
    const install = b.addInstallFile(disk, "revolution.img");
    b.step("boot-disk", "Build a bootable UEFI Revolution disk with Buddy program blocks").dependOn(&install.step);

    const x86_64 = target.result.cpu.arch == .x86_64;
    const verify = b.addSystemCommand(&.{"python3"});
    verify.addFileArg(b.path(if (x86_64) "tools/qemu_x86_efi_boot_test.py" else "tools/qemu_boot_disk_test.py"));
    verify.addFileArg(test_disk);
    if (x86_64) verify.addArgs(&.{ "--disk-bus", "sata" });
    if (!x86_64) verify.addArgs(&.{
        "--expect", "Hello from native hw!",
        "--expect", "[disk-routine] Second Buddy program started",
        "--expect", "[microcore] BUDDY DISK BOOT PASS routines=2",
    });
    const firmware_option = if (x86_64) "ovmf-firmware" else "aavmf-firmware";
    const firmware_help = if (x86_64) "x86-64 OVMF firmware used for disk boot tests" else "AArch64 UEFI firmware used for disk boot tests";
    const firmware = b.option([]const u8, firmware_option, firmware_help);
    if (firmware) |path| {
        verify.addArg("--firmware");
        verify.addFileArg(.{ .cwd_relative = path });
    }
    b.step("qemu-boot-disk-test", "Cold boot twice from the same Buddy program disk").dependOn(&verify.step);

    const pack_buddy = b.addSystemCommand(&.{"python3"});
    pack_buddy.addFileArg(b.path("tools/make_boot_disk.py"));
    pack_buddy.addFileArg(writer.getEmittedBin());
    pack_buddy.addFileArg(efi.getEmittedBin());
    pack_buddy.addFileArg(kernel);
    pack_buddy.addFileArg(owner);
    const buddy_disk = pack_buddy.addOutputFileArg("revolution-buddy.img");
    pack_buddy.addFileArg(probe);
    pack_buddy.addArg("--disk-driver");
    pack_buddy.addFileArg(disk_driver);
    pack_buddy.addArgs(&.{ "--data-mib", "8", "--heap-mib", "6", "--probe-buddy" });
    const verify_buddy = b.addSystemCommand(&.{"python3"});
    verify_buddy.addFileArg(b.path("tools/qemu_boot_disk_test.py"));
    verify_buddy.addFileArg(buddy_disk);
    verify_buddy.addArg("--buddy-store");
    if (firmware) |path| {
        verify_buddy.addArg("--firmware");
        verify_buddy.addFileArg(.{ .cwd_relative = path });
    }
    b.step("qemu-buddy-store-test", "Verify Buddy through Owner and virtio-blk over two cold boots").dependOn(&verify_buddy.step);

    const lifecycle_probe = native_block.add(b, .{
        .name = "native-set-probe",
        .source = b.path("programs/native_set_probe.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
        .imports = &.{
            .{ .name = "disk_boot_abi", .module = b.createModule(.{ .root_source_file = b.path("src/disk_boot_abi.zig"), .imports = &.{.{ .name = "revolution-abi", .module = b.modules.get("revolution-abi").? }} }) },
        },
    });
    const pack_native = b.addSystemCommand(&.{"python3"});
    pack_native.addFileArg(b.path("tools/make_boot_disk.py"));
    pack_native.addFileArg(writer.getEmittedBin());
    pack_native.addFileArg(efi.getEmittedBin());
    pack_native.addFileArg(kernel);
    pack_native.addFileArg(owner);
    const native_disk = pack_native.addOutputFileArg("revolution-native-set.img");
    pack_native.addPrefixedFileArg("20:20:7=", lifecycle_probe);
    pack_native.addPrefixedFileArg("70:21:4=", lifecycle_probe);
    pack_native.addPrefixedFileArg("70:22:4=", lifecycle_probe);
    const verify_native = b.addSystemCommand(&.{"python3"});
    verify_native.addFileArg(b.path("tools/qemu_boot_disk_test.py"));
    verify_native.addFileArg(native_disk);
    verify_native.addArg("--native-set");
    if (firmware) |path| {
        verify_native.addArg("--firmware");
        verify_native.addFileArg(.{ .cwd_relative = path });
    }
    b.step("qemu-native-set-test", "Boot and manage a multi-routine set from Buddy blocks").dependOn(&verify_native.step);
}
