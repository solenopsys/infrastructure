const std = @import("std");

pub fn build(b: *std.Build) void {
    const Arch = enum { x86_64, aarch64, riscv64 };
    const arch = b.option(Arch, "arch", "CASE guest architecture") orelse .x86_64;
    const rev = b.dependency("revolution", .{ .@"baremetal-arch" = arch });
    const kernel = rev.module("qemu_kernel");
    const app = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = kernel.resolved_target,
        .optimize = .ReleaseFast,
    });
    app.addImport("rt", rev.module("rutineset"));
    app.addImport("hal", kernel.import_table.get("hal").?);
    kernel.addImport("boot_rutines", app);
    const output = if (arch == .x86_64) "bin/case-kernel" else b.fmt("bin/case-kernel-{s}", .{@tagName(arch)});
    b.getInstallStep().dependOn(&b.addInstallFile(rev.namedLazyPath("qemu_kernel"), output).step);

    inline for (.{ false, true }) |with_model| {
        const options = b.addOptions();
        options.addOption(bool, "with_model", with_model);
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = b.graph.host,
            .optimize = if (with_model) .ReleaseSafe else .Debug,
        }) });
        tests.root_module.addImport("rt", rev.module("rutineset"));
        tests.root_module.addOptions("test_options", options);
        const run = b.addRunArtifact(tests);
        // The model blocks are read from disk at runtime and may change between runs.
        run.has_side_effects = with_model;
        run.setCwd(b.path("."));
        const step = if (with_model)
            b.step("test-model", "Run Zig tests including the converted CASE model")
        else
            b.step("test", "Run Zig unit and RutineSet tests without model files");
        step.dependOn(&run.step);
    }
}
