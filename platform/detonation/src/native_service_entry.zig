const service = @import("service").index;
const detonation = @import("root.zig");
const scenario = @import("runtime/scenario.zig");
const rt = @import("rutineset");

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    const handler = comptime switch (service) {
        0...5 => detonation.services[service].routines[0].handle,
        6 => scenario.handleClient,
        7 => scenario.handleWorker,
        8 => @import("cluster/control/ptah_worker.zig").handle,
        else => @compileError("invalid Detonation service index"),
    };
    return rt.dispatchNative(memory, capacity, handler);
}
