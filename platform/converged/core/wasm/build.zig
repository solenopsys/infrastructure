const std = @import("std");
pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const lib = b.addExecutable(.{ .name = "converged-core", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"), .target = target, .optimize = .ReleaseSmall,
    }) });
    lib.entry = .disabled;
    lib.rdynamic = true;
    lib.root_module.addImport("nrpc_envelope", b.createModule(.{
        .root_source_file = b.path("../../../../rutines/quic-transport/src/envelope.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
    }));
    b.installArtifact(lib);
}
