pub const network_app = @import("quic-test");
const rt = @import("rutineset");

pub const enabled = true;
pub const isolation: rt.Isolation = .trusted;

pub const Service = enum(rt.Endpoint) {
    bootstrap = 20,
    monitor,
    ptah,
    host_router,
    gates,
    mosaic,
};

pub const Command = enum(u16) {
    join = 0x500,
    node_ready,
    deploy,
    deploy_result,
    invoke,
    complete,
    register_local_block,
    locate_local_block,
    block_location,
};

pub const Result = enum(u32) { ok, invalid, not_found, full };

pub const Node = extern struct {
    id: u32 = 0,
    cpu_count: u32 = 0,
};

pub const State = extern struct {
    node: Node = .{},
    last_report: Node = .{},
    local_blocks: [16]u32 = @splat(0),
    block_count: u32 = 0,
};

fn one(comptime service: Service, comptime handler: anytype) rt.RutineSet {
    return .{
        .id = @backingInt(service),
        .autostart = true,
        .routines = &.{.{
            .endpoint = @backingInt(service),
            .handle = handler,
            .manages_sets = service == .ptah,
        }},
    };
}

pub const services = [_]rt.RutineSet{
    one(.bootstrap, bootstrap),
    one(.monitor, monitor),
    one(.ptah, ptah),
    one(.host_router, hostRouter),
    one(.gates, gates),
    one(.mosaic, mosaic),
};

fn bootstrap(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.join) or message.aux == 0 or message.connection_id == 0) return;
    context.data(State).node = .{ .id = message.aux, .cpu_count = message.connection_id };
    try context.send(.{
        .target = @backingInt(Service.monitor),
        .kind = @backingInt(Command.node_ready),
        .aux = message.aux,
        .connection_id = message.connection_id,
    });
}

fn monitor(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.node_ready) or message.source != @backingInt(Service.bootstrap)) return;
    context.data(State).last_report = .{ .id = message.aux, .cpu_count = message.connection_id };
}

fn ptah(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.deploy)) return;
    const id = @import("std").math.cast(rt.SetId, message.aux);
    const result: Result = if (id) |set| blk: {
        context.start(set) catch break :blk .not_found;
        break :blk .ok;
    } else .invalid;
    try reply(context, message, .deploy_result, result, 0);
}

fn gates(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.invoke)) return;
    try context.send(.{
        .target = @backingInt(Service.host_router),
        .kind = message.kind,
        .request_id = message.request_id,
        .connection_id = message.source,
        .aux = message.aux,
    });
}

fn hostRouter(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.invoke)) return;
    const client = @import("std").math.cast(rt.Endpoint, message.connection_id) orelse return;
    var request = message;
    request.source = client;
    if (message.flags & rt.delivery_error != 0) {
        return reply(context, request, .complete, .not_found, 0);
    }
    if (message.source != @backingInt(Service.gates)) return;
    const requested = @import("std").math.cast(rt.Endpoint, message.aux) orelse
        return reply(context, request, .complete, .invalid, 0);
    if (requested == 0 or isService(requested)) {
        return reply(context, request, .complete, .invalid, 0);
    }
    try context.send(.{
        .target = requested,
        .kind = message.kind,
        .request_id = message.request_id,
        .connection_id = message.connection_id,
    });
}

fn isService(endpoint: rt.Endpoint) bool {
    for (services) |set| {
        if (endpoint == set.routines[0].endpoint) return true;
    }
    return false;
}

fn mosaic(context: rt.Context, message: rt.Message) rt.Error!void {
    const state = context.data(State);
    const present = for (state.local_blocks[0..state.block_count]) |id| {
        if (id == message.aux) break true;
    } else false;

    switch (message.kind) {
        @backingInt(Command.register_local_block) => {
            if (message.aux == 0) return reply(context, message, .block_location, .invalid, 0);
            if (!present) {
                if (state.block_count == state.local_blocks.len) return reply(context, message, .block_location, .full, 0);
                state.local_blocks[state.block_count] = message.aux;
                state.block_count += 1;
            }
            try reply(context, message, .block_location, .ok, state.node.id);
        },
        @backingInt(Command.locate_local_block) => {
            try reply(context, message, .block_location, if (present) .ok else .not_found, if (present) state.node.id else 0);
        },
        else => {},
    }
}

fn reply(context: rt.Context, request: rt.Message, kind: Command, result: Result, value: u32) rt.Error!void {
    try context.send(.{
        .target = request.source,
        .kind = @backingInt(kind),
        .request_id = request.request_id,
        .status = @backingInt(result),
        .aux = value,
    });
}

pub fn run(cpu_count: u8) bool {
    @import("runtime/scenario.zig").check(cpu_count) catch return false;
    return true;
}

pub fn verifyBootImages(cpu_count: u8, images: []const rt.NativeImage) !void {
    try @import("runtime/scenario.zig").checkImages(cpu_count, images);
}

test "bootstrap, deployment, external routing and local block lookup on one node" {
    try @import("runtime/scenario.zig").check(4);
}
