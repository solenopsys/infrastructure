const std = @import("std");
const zrun = @import("zrun");
const plugins = @import("plugins.zig");

const CliContext = struct {
    section: []const u8,
    command: []const u8,
    param: []const u8,
    params: []const []const u8,
    group: []const u8 = "",
    ptah_install_script: []const u8,
    metagraph_schema: []const u8,
};

const HostContext = struct {
    cli: CliContext,
    registry: struct { revision: []const u8 = "local" } = .{},
};

const Options = struct {
    list: bool = false,
    verbose: bool = false,
    command_dirs: std.ArrayList([]const u8) = .empty,
    plugin_paths: std.ArrayList([]const u8) = .empty,
    positionals: std.ArrayList([]const u8) = .empty,
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next() orelse return error.MissingExecutableName;
    var options: Options = .{};
    while (args.next()) |arg| {
        if (options.positionals.items.len == 0 and (std.mem.eql(u8, arg, "help") or std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help"))) {
            usage();
        } else if (std.mem.eql(u8, arg, "--list") or (options.positionals.items.len == 0 and std.mem.eql(u8, arg, "list"))) {
            options.list = true;
        } else if (std.mem.eql(u8, arg, "--verbose") or std.mem.eql(u8, arg, "-v")) {
            options.verbose = true;
        } else if (std.mem.startsWith(u8, arg, "--commands=")) {
            var dirs = std.mem.splitScalar(u8, arg["--commands=".len..], ',');
            while (dirs.next()) |dir| if (dir.len > 0) try options.command_dirs.append(allocator, dir);
        } else if (std.mem.startsWith(u8, arg, "--plugins=")) {
            var paths = std.mem.splitScalar(u8, arg["--plugins=".len..], ',');
            while (paths.next()) |path| if (path.len > 0) try options.plugin_paths.append(allocator, path);
        } else {
            try options.positionals.append(allocator, arg);
        }
    }

    const positional_args = if (options.positionals.items.len > 0 and std.mem.eql(u8, options.positionals.items[0], "run"))
        options.positionals.items[1..]
    else
        options.positionals.items;
    if (!options.list and positional_args.len < 1) usage();
    const executable_dir = try std.process.executableDirPathAlloc(init.io, allocator);
    const build_dir = init.minimal.environ.getPosix("ORGANIC_BUILD_DIR") orelse executable_dir;
    const default_plugin_dir = try std.fmt.allocPrint(allocator, "{s}/plugins", .{build_dir});
    const buddy_path = init.minimal.environ.getPosix("ORGANIC_BUDDY_PATH") orelse try std.fmt.allocPrint(allocator, "{s}/organic.buddy", .{build_dir});
    const index_path = init.minimal.environ.getPosix("ORGANIC_INDEX") orelse try std.fmt.allocPrint(allocator, "{s}/organic.json", .{build_dir});
    const index_bytes = std.Io.Dir.cwd().readFileAlloc(init.io, index_path, allocator, .limited(4 * 1024 * 1024)) catch |err| {
        std.debug.print("organic: cannot read command index {s}: {s}\nSet ORGANIC_INDEX to a local command index.\n", .{ index_path, @errorName(err) });
        std.process.exit(1);
    };
    const parsed_index = try std.json.parseFromSliceLeaky(std.json.Value, allocator, index_bytes, .{});
    const artifacts = objectField(parsed_index, "artifacts") orelse return error.InvalidCommandIndex;
    var stdout_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);
    if (options.list) {
        try printSections(artifacts, &stdout.interface);
        try stdout.interface.flush();
        return;
    }

    const section = positional_args[0];
    const command = if (positional_args.len > 1) positional_args[1] else "help";
    const params = if (positional_args.len > 2) positional_args[2..] else &.{};
    if (!validName(section)) return usage();

    const selected = findSection(artifacts, section) orelse {
        std.debug.print("Unknown section: {s}\n\nSupported commands:\n", .{section});
        try printSections(artifacts, &stdout.interface);
        try stdout.interface.flush();
        std.process.exit(2);
    };
    const artifact_path = try findArtifact(allocator, init.io, options.command_dirs.items, build_dir, selected.group, section);
    if (options.verbose) std.debug.print("[organic] section={s} command={s} bytecode={s}\n", .{ section, command, artifact_path });

    var param = try std.mem.join(allocator, " ", params);
    if (params.len == 1) {
        const argument = params[0];
        const json_path = if (std.mem.startsWith(u8, argument, "@")) argument[1..] else if (std.mem.endsWith(u8, argument, ".json")) argument else null;
        if (json_path) |path| {
            if (path.len == 0) return error.MissingJsonFilePath;
            param = try std.Io.Dir.cwd().readFileAlloc(init.io, path, allocator, .limited(4 * 1024 * 1024));
        }
    }
    const host_json = try std.json.Stringify.valueAlloc(allocator, HostContext{
        .cli = .{
            .section = section,
            .command = command,
            .param = param,
            .params = params,
            .group = selected.group,
            .ptah_install_script = try std.fmt.allocPrint(allocator, "{s}/assets/ptah/install-service.sh", .{build_dir}),
            .metagraph_schema = try std.fmt.allocPrint(allocator, "{s}/assets/metagraph/metagraph-schema", .{build_dir}),
        },
        .registry = .{ .revision = stringField(parsed_index, "revision") orelse "local" },
    }, .{});
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, artifact_path, allocator, .limited(16 * 1024 * 1024));
    var modules = zrun.module_registry.ModuleRegistry.init(allocator);
    defer modules.deinit();
    try modules.load(section, bytes);
    const loaded = modules.getModule(section) orelse return error.LoadedModuleMissing;
    var plugin_context = plugins.Context{
        .buddy_path = buddy_path,
        .allocator = allocator,
        .nrpc = .{
            .address = envOr(init.minimal.environ.getPosix("NRPC_ADDRESS"), "127.0.0.1"),
            .port = envPort(init.minimal.environ.getPosix("NRPC_PORT"), 4434),
            .server_name = envOr(init.minimal.environ.getPosix("NRPC_SERVER_NAME"), "localhost"),
            .ca_file = envOr(init.minimal.environ.getPosix("NRPC_CA_FILE"), "ca.crt"),
            .alpn = envOr(init.minimal.environ.getPosix("NRPC_ALPN"), "solenopsys-rpc/1"),
            .identity = envOr(init.minimal.environ.getPosix("NRPC_IDENTITY"), "organic"),
            .service_target = envOr(init.minimal.environ.getPosix("NRPC_TARGET"), "services"),
            .timeout_ms = envU32(init.minimal.environ.getPosix("NRPC_TIMEOUT_MS"), 5_000),
            .service = envOr(init.minimal.environ.getPosix("NRPC_SERVICE"), ""),
        },
    };
    defer plugin_context.deinit();
    try plugin_context.loadDirectory(init.io, default_plugin_dir);
    if (init.minimal.environ.getPosix("ORGANIC_PLUGIN_DIR")) |plugin_dirs| {
        var paths = std.mem.splitScalar(u8, plugin_dirs, ',');
        while (paths.next()) |path| if (path.len > 0) try plugin_context.loadDirectory(init.io, path);
    }
    for (options.plugin_paths.items) |path| {
        if (std.mem.endsWith(u8, path, ".so")) {
            try plugin_context.loadPath(path);
        } else {
            try plugin_context.loadDirectory(init.io, path);
        }
    }
    const session = try zrun.execution.AsyncSession.create(allocator, loaded.root, .{
        .host_json = host_json,
        .plugin_context = &plugin_context,
        .plugin_call = plugins.call,
    });
    defer session.deinit();
    var outcome = try session.start();
    while (outcome == .suspended) {
        if (session.pendingHostTask() != null) {
            std.debug.print("organic: async plugins are not enabled in this release\n", .{});
            return error.PluginDispatchUnavailable;
        }
        outcome = try session.resumeExecution(.{ .resolved = outcome.suspended.awaited });
    }
    var stderr_buffer: [4096]u8 = undefined;
    var stderr = std.Io.File.stderr().writer(init.io, &stderr_buffer);
    switch (outcome) {
        .value => |value| try session.writeResult(value),
        .thrown => |value| try session.writeError(value),
        .suspended => unreachable,
    }
    try stdout.interface.writeAll(session.outputBytes());
    try stderr.interface.writeAll(session.errorBytes());
    try stdout.interface.flush();
    try stderr.interface.flush();
    if (outcome == .thrown) std.process.exit(1);
}

const SelectedSection = struct { group: []const u8 };

fn findSection(artifacts: std.json.Value, section: []const u8) ?SelectedSection {
    const object = switch (artifacts) {
        .object => |value| value,
        else => return null,
    };
    var iterator = object.iterator();
    while (iterator.next()) |entry| {
        const key = entry.key_ptr.*;
        const slash = std.mem.indexOfScalar(u8, key, '/') orelse continue;
        if (std.mem.eql(u8, key[slash + 1 ..], section)) return .{ .group = key[0..slash] };
    }
    return null;
}

fn findArtifact(allocator: std.mem.Allocator, io: std.Io, dirs: []const []const u8, build_dir: []const u8, group: []const u8, section: []const u8) ![]const u8 {
    for (dirs) |dir| {
        const candidate = try std.fmt.allocPrint(allocator, "{s}/{s}.zbc", .{ dir, section });
        if (std.Io.Dir.cwd().access(io, candidate, .{})) |_| return candidate else |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        }
    }
    return std.fmt.allocPrint(allocator, "{s}/artifacts/{s}/{s}.zbc", .{ build_dir, group, section });
}

fn printSections(artifacts: std.json.Value, output: *std.Io.Writer) !void {
    const object = switch (artifacts) {
        .object => |value| value,
        else => return error.InvalidCommandIndex,
    };
    if (object.count() == 0) return output.writeAll("No commands available.\n");
    var names: std.ArrayList([]const u8) = .empty;
    const allocator = std.heap.page_allocator;
    var iterator = object.iterator();
    while (iterator.next()) |entry| {
        const key = entry.key_ptr.*;
        const slash = std.mem.indexOfScalar(u8, key, '/') orelse continue;
        try names.append(allocator, key[slash + 1 ..]);
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lessThan(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.mem.lessThan(u8, lhs, rhs);
        }
    }.lessThan);
    var last: ?[]const u8 = null;
    for (names.items) |name| {
        if (last) |previous| if (std.mem.eql(u8, previous, name)) continue;
        try output.print("  {s}\n", .{name});
        last = name;
    }
}

fn objectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    const object = switch (value) {
        .object => |item| item,
        else => return null,
    };
    return object.get(key);
}

fn stringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .string => |item| item,
        else => null,
    };
}

fn envOr(value: ?[]const u8, fallback: []const u8) []const u8 {
    return value orelse fallback;
}

fn envPort(value: ?[]const u8, fallback: u16) u16 {
    const raw = value orelse return fallback;
    return std.fmt.parseInt(u16, raw, 10) catch fallback;
}

fn envU32(value: ?[]const u8, fallback: u32) u32 {
    const raw = value orelse return fallback;
    return std.fmt.parseInt(u32, raw, 10) catch fallback;
}

fn validName(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return false;
    return true;
}

fn usage() noreturn {
    std.debug.print("Organic\n\n  o list\n  o <section> [command] [JSON arguments]\n  o <section> --help\n  o help\n", .{});
    std.process.exit(2);
}
