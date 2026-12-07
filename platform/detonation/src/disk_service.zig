const service = @import("service").index;
const detonation = @import("root.zig");
const scenario = @import("scenario.zig");
const Call = @import("revolution-abi").rutine.Call;
const rt = @import("rutineset");

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity != @sizeOf(Call) or @intFromPtr(memory) % @alignOf(Call) != 0) return 0;
    const call: *const Call = @ptrCast(@alignCast(memory));
    if (!call.valid()) return 0;
    const handler = comptime switch (service) {
        0...5 => detonation.services[service].routines[0].handle,
        6 => scenario.handleClient,
        7 => scenario.handleWorker,
        else => @compileError("invalid Detonation service index"),
    };
    const routine: rt.Routine = .{
        .endpoint = call.endpoint,
        .handle = handler,
        .manages_sets = service == 2,
    };
    handler(.{ .routine = &routine, .native = call }, call.message) catch return 0;
    return 1;
}
