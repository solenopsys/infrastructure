const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Prioritize performance, safety, or binary size") orelse .safe;
    const release = b.option([]const u8, "release", "TigerBeetle wire compatibility release") orelse "0.16.4";
    const release_client_min = b.option([]const u8, "release_client_min", "Minimum compatible TigerBeetle client release") orelse "0.16.4";
    const with_quic = b.option(bool, "with_quic", "Build the QUIC transport integration") orelse false;

    var query = target.query;
    if (target.result.cpu.arch == .x86_64) {
        query.cpu_features_add.addFeatureSet(std.Target.x86.featureSet(&.{ .aes, .avx }));
    } else if (target.result.cpu.arch == .aarch64) {
        query.cpu_features_add.addFeatureSet(std.Target.aarch64.featureSet(&.{.aes}));
    }
    const resolved = b.resolveTargetQuery(query);
    const source = b.path("src");

    const stdx = b.createModule(.{
        .root_source_file = source.path(b, "stdx/stdx.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    const stdx_options = b.addOptions();
    stdx_options.addOption(bool, "benchmark", false);
    stdx.addOptions("test_options", stdx_options);

    const vsr_options = b.addOptions();
    vsr_options.addOption(?[40]u8, "git_commit", null);
    vsr_options.addOption(bool, "config_verify", true);
    vsr_options.addOption(bool, "unit_tests", false);
    vsr_options.addOption(bool, "embedded", true);
    vsr_options.addOption([]const u8, "release", release);
    vsr_options.addOption([]const u8, "release_client_min", release_client_min);

    const abi = b.createModule(.{
        .root_source_file = source.path(b, "abi.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    const core = b.addModule("vsr", .{
        .root_source_file = source.path(b, "core.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    core.addImport("stdx", stdx);
    core.addImport("abi", abi);
    if (with_quic) {
        const quic_dep = b.lazyDependency("quic", .{ .target = resolved, .optimize = optimize }) orelse return;
        core.addImport("quic", quic_dep.module("wt"));
    }
    core.addOptions("vsr_options", vsr_options);
    core.link_libc = resolved.result.os.tag != .freestanding;

    const embedded = b.addObject(.{
        .name = "vsr_embedded",
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "embedded_typecheck.zig"),
            .target = resolved,
            .optimize = optimize,
            .imports = &.{.{ .name = "vsr", .module = core }},
        }),
    });
    b.step("check-embedded", "Compile application replica and platform interfaces").dependOn(&embedded.step);

    const tigerbeetle = b.addModule("vsr-tigerbeetle", .{
        .root_source_file = source.path(b, "tigerbeetle.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    tigerbeetle.addImport("vsr", core);
    tigerbeetle.addImport("stdx", stdx);
    tigerbeetle.addImport("abi", abi);
    tigerbeetle.addOptions("vsr_options", vsr_options);

    const snapshot_typecheck_module = b.createModule(.{
        .root_source_file = source.path(b, "snapshot_typecheck.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    snapshot_typecheck_module.addImport("stdx", stdx);
    snapshot_typecheck_module.addImport("abi", abi);
    snapshot_typecheck_module.addImport("vsr", core);
    snapshot_typecheck_module.addImport("vsr-tigerbeetle", tigerbeetle);
    snapshot_typecheck_module.addOptions("vsr_options", vsr_options);
    const snapshot_typecheck = b.addObject(.{
        .name = "vsr_snapshot_typecheck",
        .root_module = snapshot_typecheck_module,
    });

    const application_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "application_test.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_application_tests = b.addRunArtifact(application_tests);
    const application_state_machine_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "application_state_machine.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_application_state_machine_tests = b.addRunArtifact(application_state_machine_tests);
    const grid_metadata_scrubber_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "consensus/grid_metadata_scrubber.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_grid_metadata_scrubber_tests = b.addRunArtifact(grid_metadata_scrubber_tests);
    const grid_block_type_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "consensus/grid_block_type.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_grid_block_type_tests = b.addRunArtifact(grid_block_type_tests);
    const journal_storage_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "consensus/journal_storage.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_journal_storage_tests = b.addRunArtifact(journal_storage_tests);
    const consensus_algorithm_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "consensus/marzullo.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_consensus_algorithm_tests = b.addRunArtifact(consensus_algorithm_tests);
    const checkpoint_policy_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = source.path(b, "consensus/checkpoint.zig"),
            .target = resolved,
            .optimize = optimize,
        }),
    });
    const run_checkpoint_policy_tests = b.addRunArtifact(checkpoint_policy_tests);

    const fault_detector_test_module = b.createModule(.{
        .root_source_file = source.path(b, "consensus/fault_detector.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    fault_detector_test_module.addImport("stdx", stdx);
    const fault_detector_tests = b.addTest(.{ .root_module = fault_detector_test_module });
    const run_fault_detector_tests = b.addRunArtifact(fault_detector_tests);

    const checksum_test_module = b.createModule(.{
        .root_source_file = source.path(b, "consensus/checksum.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    checksum_test_module.addImport("stdx", stdx);
    const checksum_tests = b.addTest(.{ .root_module = checksum_test_module });
    const run_checksum_tests = b.addRunArtifact(checksum_tests);

    // The simulator's assertions and recovery cases are authored for the
    // minimal test profile (32 WAL slots), not the embedded 256-slot profile.
    const replica_test_options = b.addOptions();
    replica_test_options.addOption(?[40]u8, "git_commit", null);
    replica_test_options.addOption(bool, "config_verify", true);
    replica_test_options.addOption(bool, "unit_tests", true);
    replica_test_options.addOption(bool, "embedded", false);
    replica_test_options.addOption([]const u8, "release", release);
    replica_test_options.addOption([]const u8, "release_client_min", release_client_min);

    // The replica simulator compiles the same consensus source with its small
    // test configuration. Keep its module graph separate from the production
    // library so constants and dependent types use one consistent profile.
    const replica_test_core = b.createModule(.{
        .root_source_file = source.path(b, "core.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    replica_test_core.addImport("stdx", stdx);
    replica_test_core.addImport("abi", abi);
    replica_test_core.addOptions("vsr_options", replica_test_options);
    replica_test_core.link_libc = true;

    const replica_test_tigerbeetle = b.createModule(.{
        .root_source_file = source.path(b, "tigerbeetle.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    replica_test_tigerbeetle.addImport("vsr", replica_test_core);
    replica_test_tigerbeetle.addImport("stdx", stdx);
    replica_test_tigerbeetle.addImport("abi", abi);
    replica_test_tigerbeetle.addOptions("vsr_options", replica_test_options);

    const replica_test_module = b.createModule(.{
        .root_source_file = source.path(b, "replica_test.zig"),
        .target = resolved,
        .optimize = optimize,
    });
    replica_test_module.addImport("stdx", stdx);
    replica_test_module.addImport("abi", abi);
    replica_test_module.addImport("vsr", replica_test_core);
    replica_test_module.addImport("vsr-tigerbeetle", replica_test_tigerbeetle);
    replica_test_module.addOptions("vsr_options", replica_test_options);
    const replica_tests = b.addTest(.{ .root_module = replica_test_module });
    const run_replica_tests = b.addRunArtifact(replica_tests);
    const replica_test_step = b.step(
        "test-replica",
        "Compile and run VSR quorum, recovery, and checkpoint simulations",
    );
    replica_test_step.dependOn(&run_replica_tests.step);

    const test_step = b.step("test", "Run VSR application and transport-independent consensus tests");
    test_step.dependOn(&snapshot_typecheck.step);
    test_step.dependOn(&run_application_tests.step);
    test_step.dependOn(&run_application_state_machine_tests.step);
    test_step.dependOn(&run_grid_metadata_scrubber_tests.step);
    test_step.dependOn(&run_grid_block_type_tests.step);
    test_step.dependOn(&run_journal_storage_tests.step);
    test_step.dependOn(&run_consensus_algorithm_tests.step);
    test_step.dependOn(&run_checkpoint_policy_tests.step);
    test_step.dependOn(&run_fault_detector_tests.step);
    test_step.dependOn(&run_checksum_tests.step);
}
