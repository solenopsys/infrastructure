//! Native Detonation routine exposing the boot page over HTTP.
const http = @import("http-service");
const rt = @import("rutineset");

const api = @import("hw_http_state.zig");

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    return rt.dispatchNative(memory, capacity, handle);
}

fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != api.tick or message.source != 1) return error.InvalidConfiguration;
    const state = context.data(api.State);
    if (!http.poll(state.bus, .{ .page = .{ .path = "/hw", .body = state.data[0..state.length] } }))
        return error.InvalidConfiguration;
}
