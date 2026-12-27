//! Two endpoints used by the Ptah lifecycle acceptance workload.
const rt = @import("rutineset");

pub const set_id: rt.SetId = 40;
pub const primary: rt.Endpoint = 40;
pub const secondary: rt.Endpoint = 41;
pub const check: u16 = 0x7300;
pub const ready: u16 = 0x7301;

var launched = false;

pub fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind == rt.started and message.source == 0) {
        launched = true;
        return;
    }
    if (message.kind != check) return;
    if (!launched) return error.InvalidConfiguration;
    switch (context.routine.endpoint) {
        primary => try context.send(.{ .target = secondary, .kind = check, .aux = message.source }),
        secondary => {
            if (message.source != primary or message.aux == 0 or message.aux > @as(rt.Endpoint, 65535))
                return error.InvalidConfiguration;
            try context.send(.{ .target = @intCast(message.aux), .kind = ready });
        },
        else => return error.InvalidConfiguration,
    }
}
