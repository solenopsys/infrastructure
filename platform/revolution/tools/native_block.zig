const std = @import("std");

pub const Options = struct {
    name: []const u8,
    source: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    imports: []const Import = &.{},
};

pub const Import = struct {
    name: []const u8,
    module: *std.Build.Module,
};

/// Build any Microcore ABI v1 source as a relocatable MCB1 native block.
pub fn add(b: *std.Build, options: Options) std.Build.LazyPath {
    var supplied_ipc_module: ?*std.Build.Module = null;
    var supplied_storage_module: ?*std.Build.Module = null;
    for (options.imports) |import| {
        if (std.mem.eql(u8, import.name, "ipc_abi")) supplied_ipc_module = import.module;
        if (std.mem.eql(u8, import.name, "storage_abi")) supplied_storage_module = import.module;
    }
    const module = b.createModule(.{
        .root_source_file = options.source,
        .target = options.target,
        .optimize = options.optimize,
        .pic = true,
    });
    const ipc_module = supplied_ipc_module orelse b.createModule(.{
        .root_source_file = b.path("src/ipc_abi.zig"),
        .target = options.target,
        .optimize = options.optimize,
    });
    if (supplied_ipc_module == null) ipc_module.addImport("revolution-abi", b.modules.get("revolution-abi").?);
    module.addImport("revolution-abi", b.modules.get("revolution-abi").?);
    const net_module = b.createModule(.{
        .root_source_file = b.path("src/net_abi.zig"),
        .target = options.target,
        .optimize = options.optimize,
    });
    net_module.addImport("ipc_abi", ipc_module);
    module.addImport("net_abi", net_module);
    const storage_module = supplied_storage_module orelse b.createModule(.{
        .root_source_file = b.path("src/storage_abi.zig"),
        .target = options.target,
        .optimize = options.optimize,
    });
    storage_module.addImport("ipc_abi", ipc_module);
    module.addImport("storage_abi", storage_module);
    for (options.imports) |import| {
        if (!std.mem.eql(u8, import.name, "ipc_abi") and !std.mem.eql(u8, import.name, "storage_abi")) {
            module.addImport(import.name, import.module);
        }
    }
    const buddy = b.dependency("buddy", .{});
    module.addImport("buddy_allocator", b.createModule(.{
        .root_source_file = buddy.path("src/allocator.zig"),
        .target = options.target,
        .optimize = options.optimize,
    }));
    module.addImport("buddy_format", b.createModule(.{
        .root_source_file = buddy.path("src/format.zig"),
        .target = options.target,
        .optimize = options.optimize,
    }));
    module.addImport("ipc_abi", ipc_module);
    const executable = b.addExecutable(.{
        .name = options.name,
        .root_module = module,
    });
    executable.setLinkerScript(b.path("tools/native_block.ld"));
    executable.entry = .disabled;

    const pack = b.addSystemCommand(&.{"python3"});
    pack.addFileArg(b.path("tools/pack_mcb.py"));
    pack.addFileArg(executable.getEmittedBin());
    return pack.addOutputFileArg(b.fmt("{s}.mcb", .{options.name}));
}
