const std = @import("std");

pub fn build(b: *std.Build) void {
    const module = b.addModule("behemoth", .{
        .root_source_file = b.path("src/root.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
    });
    const run = b.addRunArtifact(b.addTest(.{ .root_module = module }));
    const test_step = b.step("test", "Run the format and engine tests");
    test_step.dependOn(&run.step);

    const benchmark = b.createModule(.{
        .root_source_file = b.path("src/bench/table.zig"),
        .target = module.resolved_target.?,
        .optimize = .ReleaseFast,
        .imports = &.{.{ .name = "behemoth", .module = module }},
    });
    const run_benchmark = b.addRunArtifact(b.addExecutable(.{ .name = "bench-table", .root_module = benchmark }));
    b.step("bench-table", "Load and query one million rows in memory").dependOn(&run_benchmark.step);

    const kv_benchmark = b.createModule(.{
        .root_source_file = b.path("src/bench/kv.zig"),
        .target = module.resolved_target.?,
        .optimize = .ReleaseFast,
        .imports = &.{.{ .name = "behemoth", .module = module }},
    });
    const run_kv = b.addRunArtifact(b.addExecutable(.{ .name = "bench-kv", .root_module = kv_benchmark }));
    b.step("bench-kv", "Load and query one million KV pairs in memory").dependOn(&run_kv.step);

    const catalog_benchmark = b.createModule(.{
        .root_source_file = b.path("src/bench/catalog.zig"),
        .target = module.resolved_target.?,
        .optimize = .ReleaseFast,
        .imports = &.{.{ .name = "behemoth", .module = module }},
    });
    const run_catalog = b.addRunArtifact(b.addExecutable(.{ .name = "bench-catalog", .root_module = catalog_benchmark }));
    b.step("bench-catalog", "Load one million orders and query one visible page").dependOn(&run_catalog.step);

    const records_benchmark = b.createModule(.{
        .root_source_file = b.path("src/bench/records.zig"),
        .target = module.resolved_target.?,
        .optimize = .ReleaseFast,
        .imports = &.{.{ .name = "behemoth", .module = module }},
    });
    const run_records = b.addRunArtifact(b.addExecutable(.{ .name = "bench-records", .root_module = records_benchmark }));
    b.step("bench-records", "Load one million indexed records in each format and run a page and grouped query").dependOn(&run_records.step);

    if (b.option([]const u8, "revolution-abi-dir", "Path to Revolution ABI for disk volume tests")) |directory| {
        const abi = b.createModule(.{ .root_source_file = .{ .cwd_relative = b.pathResolve(&.{ directory, "root.zig" }) } });
        const volume = b.createModule(.{
            .root_source_file = b.path("src/storage/revolution.zig"),
            .target = module.resolved_target.?,
            .optimize = module.optimize.?,
            .imports = &.{ .{ .name = "behemoth", .module = module }, .{ .name = "revolution-abi", .module = abi } },
        });
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = volume })).step);
    }

    if (b.option([]const u8, "buddy-dir", "Path to the Buddy project for file-backed tests")) |directory| {
        const buddy = b.createModule(.{
            .root_source_file = .{ .cwd_relative = b.pathResolve(&.{ directory, "src/root.zig" }) },
            .target = module.resolved_target.?,
            .optimize = module.optimize.?,
            .link_libc = true,
        });
        const adapter = b.addModule("behemoth_buddy", .{
            .root_source_file = b.path("src/storage/buddy_backend.zig"),
            .target = module.resolved_target.?,
            .optimize = module.optimize.?,
            .link_libc = true,
            .imports = &.{
                .{ .name = "behemoth", .module = module },
                .{ .name = "buddy", .module = buddy },
            },
        });
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = adapter })).step);
        const integration = b.createModule(.{
            .root_source_file = b.path("src/tests/buddy.zig"),
            .target = module.resolved_target.?,
            .optimize = module.optimize.?,
            .link_libc = true,
            .imports = &.{
                .{ .name = "behemoth", .module = module },
                .{ .name = "behemoth_buddy", .module = adapter },
                .{ .name = "buddy", .module = buddy },
            },
        });
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = integration })).step);
        const file_benchmark = b.createModule(.{
            .root_source_file = b.path("src/bench/buddy.zig"),
            .target = module.resolved_target.?,
            .optimize = .ReleaseFast,
            .link_libc = true,
            .imports = &.{
                .{ .name = "behemoth", .module = module },
                .{ .name = "behemoth_buddy", .module = adapter },
                .{ .name = "buddy", .module = buddy },
            },
        });
        const file_executable = b.addExecutable(.{ .name = "bench-table-buddy", .root_module = file_benchmark });
        const run_file = b.addRunArtifact(file_executable);
        b.step("bench-table-buddy", "Load and query one million rows in a temporary Buddy file").dependOn(&run_file.step);
        const run_file_records = b.addRunArtifact(file_executable);
        run_file_records.addArg("records");
        b.step("bench-records-buddy", "Load and query one million indexed records in a temporary Buddy file").dependOn(&run_file_records.step);
        const kv_file_benchmark = b.createModule(.{
            .root_source_file = b.path("src/bench/kv_buddy.zig"),
            .target = module.resolved_target.?,
            .optimize = .ReleaseFast,
            .link_libc = true,
            .imports = &.{
                .{ .name = "behemoth", .module = module },
                .{ .name = "behemoth_buddy", .module = adapter },
                .{ .name = "buddy", .module = buddy },
            },
        });
        const run_kv_file = b.addRunArtifact(b.addExecutable(.{ .name = "bench-kv-buddy", .root_module = kv_file_benchmark }));
        b.step("bench-kv-buddy", "Load and query one million KV pairs in a temporary Buddy file").dependOn(&run_kv_file.step);
    }
}
