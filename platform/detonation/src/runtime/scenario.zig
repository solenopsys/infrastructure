const rt = @import("rutineset");
const detonation = @import("../root.zig");

pub const client: rt.Endpoint = 1;
pub const worker: rt.Endpoint = 2;

const sets = detonation.services ++ [_]rt.RutineSet{
    .{ .id = client, .routines = &.{.{ .endpoint = client, .handle = handleClient }}, .autostart = true },
    .{ .id = worker, .routines = &.{.{ .endpoint = worker, .handle = handleWorker }} },
};

// Boot allocates these once in BSS. Each check resets the scenario before use.
var runtime: rt.Runtime = .{};
const ScenarioState = extern struct {
    node: detonation.State = .{},
    results: u8 = 0,
};
var state: ScenarioState = .{};

pub fn check(cpu_count: u8) !void {
    try checkSets(cpu_count, &sets, &.{});
}

pub fn checkImages(cpu_count: u8, images: []const rt.NativeImage) !void {
    try checkSets(cpu_count, &.{}, images);
}

fn checkSets(cpu_count: u8, loaded_sets: []const rt.RutineSet, images: []const rt.NativeImage) !void {
    state = .{};
    if (runtime.init(loaded_sets, .hardware, &state.node)) |_| {
        return error.MissingIsolationCheck;
    } else |err| {
        if (err != error.Unsupported) return err;
    }
    try runtime.init(loaded_sets, detonation.isolation, &state.node);

    try runtime.installImages(images);
    const client_routine = runtime.findRoutine(client) orelse return error.MissingClient;
    const context: rt.Context = .{ .runtime = &runtime, .routine = client_routine };
    try context.send(.{
        .target = @backingInt(detonation.Service.bootstrap),
        .kind = @backingInt(detonation.Command.join),
        .aux = 7,
        .connection_id = cpu_count,
    });
    try context.send(.{
        .target = @backingInt(detonation.Service.ptah),
        .kind = @backingInt(detonation.Command.deploy),
        .request_id = 1,
        .aux = worker,
    });
    try context.send(.{
        .target = @backingInt(detonation.Service.gates),
        .kind = @backingInt(detonation.Command.invoke),
        .request_id = 2,
        .aux = worker,
    });

    try runtime.tick();
    try runtime.tick();
    if (state.node.last_report.id != 7 or state.node.last_report.cpu_count != cpu_count) return error.MissingReport;

    try context.send(.{
        .target = @backingInt(detonation.Service.mosaic),
        .kind = @backingInt(detonation.Command.register_local_block),
        .request_id = 3,
        .aux = 12,
    });
    try context.send(.{
        .target = @backingInt(detonation.Service.mosaic),
        .kind = @backingInt(detonation.Command.locate_local_block),
        .request_id = 4,
        .aux = 12,
    });
    try context.send(.{
        .target = @backingInt(detonation.Service.gates),
        .kind = @backingInt(detonation.Command.invoke),
        .request_id = 5,
        .aux = 777,
    });
    for (0..8) |_| try runtime.tick();
    if (state.results != 0b1_1111 or runtime.bus.rejected != 1) return error.MissingResponse;
}

pub fn handleClient(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.request_id == 0 or message.request_id > 5) return;
    if (message.request_id != 5 and message.status != 0) return;
    const expected = switch (message.request_id) {
        1 => message.kind == @backingInt(detonation.Command.deploy_result),
        2 => message.kind == @backingInt(detonation.Command.complete) and message.source == worker,
        3, 4 => message.kind == @backingInt(detonation.Command.block_location) and message.aux == 7,
        5 => message.kind == @backingInt(detonation.Command.complete) and message.source == @backingInt(detonation.Service.host_router) and message.status == @backingInt(detonation.Result.not_found),
        else => unreachable,
    };
    if (expected) {
        const state_for_client: *ScenarioState = @fieldParentPtr("node", context.data(detonation.State));
        state_for_client.results |= @as(u8, 1) << @intCast(message.request_id - 1);
    }
}

pub fn handleWorker(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind == @backingInt(detonation.Command.invoke)) {
        try context.send(.{
            .target = @intCast(message.connection_id),
            .kind = @backingInt(detonation.Command.complete),
            .request_id = message.request_id,
        });
    }
}
