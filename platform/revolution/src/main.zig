const std = @import("std");
const Message = @import("core/message.zig").Message;
const Ring = @import("core/ring.zig").Ring;
const Registry = @import("core/region.zig").Registry;
const Core = @import("core/microcore.zig").Core;

const Q = Ring(64);

pub fn main() !void {
    var requests = [4]Q{ Q.init(), Q.init(), Q.init(), Q.init() };
    var replies = [4]Q{ Q.init(), Q.init(), Q.init(), Q.init() };
    var regions = [4]Registry{ .{}, .{}, .{}, .{} };
    var cores: [4]Core = undefined;
    for (0..4) |i| {
        var outgoing: [4]*Q = undefined;
        for (0..4) |j| outgoing[j] = &replies[j];
        cores[i] = Core.init(@intCast(i), &requests[i], &replies[i], outgoing, &regions[i]);
    }

    var request = Message{ .request_id = 1, .source_core = 0, .target_core = 2, .handler_id = 1 };
    @import("core/message.zig").setI64Pair(&request, 20, 22);
    if (!requests[2].push(request)) return error.QueueFull;
    cores[2].wake_pending.store(true, .release);
    for (&cores) |*core| core.step();

    if (replies[0].pop()) |response| {
        const value = @as(*align(1) const i64, @ptrCast(&response.payload[0])).*;
        std.debug.print("microcore cores=4 request={d} target={d} status={d} result={d}\n", .{
            response.request_id,
            response.source_core,
            response.status,
            value,
        });
    } else return error.MissingResponse;
}
