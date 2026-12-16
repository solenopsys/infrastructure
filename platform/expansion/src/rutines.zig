const std = @import("std");
const rt = @import("rutineset");

pub const isolation: rt.Isolation = .trusted;

/// Expansion control-plane endpoints running as Revolution RutineSets on Detonation clusters.
pub const Service = enum(rt.Endpoint) {
    directory = 30,
    scheduler = 31,
    replicator = 32,
    settlement = 33,
};

pub const Command = enum(u16) {
    register_cluster = 0x600,
    register_block,
    locate_block,
    block_sources,
    schedule_workload,
    workload_placed,
    copy_block,
    usage_receipt,
};

pub const Result = enum(u32) { ok, invalid, not_found, full };

pub const ClusterSlot = extern struct {
    cluster_id: u32 = 0,
    region: u16 = 0,
    reputation: u16 = 500,
    free_cpu: u32 = 0,
};

pub const BlockSlot = extern struct {
    block_id: u32 = 0,
    cluster_id: u32 = 0,
    demand: u32 = 0,
};

/// Fixed-size baremetal-friendly state for Expansion RutineSet services.
pub const State = extern struct {
    clusters: [16]ClusterSlot = @splat(.{}),
    cluster_count: u32 = 0,
    blocks: [32]BlockSlot = @splat(.{}),
    block_count: u32 = 0,
    scheduled_count: u32 = 0,
    copy_commands_issued: u32 = 0,
    receipts_batched: u32 = 0,
};

fn one(comptime service: Service, comptime handler: anytype) rt.RutineSet {
    return .{
        .id = @backingInt(service),
        .autostart = true,
        .routines = &.{.{
            .endpoint = @backingInt(service),
            .handle = handler,
        }},
    };
}

pub const services = [_]rt.RutineSet{
    one(.directory, handleDirectory),
    one(.scheduler, handleScheduler),
    one(.replicator, handleReplicator),
    one(.settlement, handleSettlement),
};

fn handleDirectory(context: rt.Context, message: rt.Message) rt.Error!void {
    const st = context.data(State);
    switch (message.kind) {
        @backingInt(Command.register_block) => {
            if (message.aux == 0 or message.connection_id == 0) return;
            if (st.block_count < st.blocks.len) {
                st.blocks[st.block_count] = .{
                    .block_id = message.aux,
                    .cluster_id = message.connection_id,
                    .demand = 0,
                };
                st.block_count += 1;
            }
        },
        @backingInt(Command.locate_block) => {
            for (st.blocks[0..st.block_count]) |*b| {
                if (b.block_id == message.aux) {
                    b.demand += 1;
                    // Trigger cascade replication command when demand crosses threshold.
                    if (b.demand == 3) {
                        try context.send(.{
                            .target = @backingInt(Service.replicator),
                            .kind = @backingInt(Command.copy_block),
                            .aux = b.block_id,
                            .connection_id = b.cluster_id,
                        });
                    }
                    try context.send(.{
                        .target = message.source,
                        .kind = @backingInt(Command.block_sources),
                        .request_id = message.request_id,
                        .status = @backingInt(Result.ok),
                        .aux = b.cluster_id,
                    });
                    return;
                }
            }
            try context.send(.{
                .target = message.source,
                .kind = @backingInt(Command.block_sources),
                .request_id = message.request_id,
                .status = @backingInt(Result.not_found),
            });
        },
        else => {},
    }
}

fn handleScheduler(context: rt.Context, message: rt.Message) rt.Error!void {
    const st = context.data(State);
    switch (message.kind) {
        @backingInt(Command.register_cluster) => {
            if (message.aux == 0 or st.cluster_count >= st.clusters.len) return;
            st.clusters[st.cluster_count] = .{
                .cluster_id = message.aux,
                .region = @truncate(message.flags),
                .free_cpu = message.connection_id,
            };
            st.cluster_count += 1;
        },
        @backingInt(Command.schedule_workload) => {
            const need_cpu = message.connection_id;
            for (st.clusters[0..st.cluster_count]) |*c| {
                if (c.free_cpu >= need_cpu) {
                    c.free_cpu -= need_cpu;
                    st.scheduled_count += 1;
                    try context.send(.{
                        .target = message.source,
                        .kind = @backingInt(Command.workload_placed),
                        .request_id = message.request_id,
                        .status = @backingInt(Result.ok),
                        .aux = c.cluster_id,
                    });
                    try context.send(.{
                        .target = @backingInt(Service.settlement),
                        .kind = @backingInt(Command.usage_receipt),
                        .aux = c.cluster_id,
                        .connection_id = need_cpu,
                    });
                    return;
                }
            }
            try context.send(.{
                .target = message.source,
                .kind = @backingInt(Command.workload_placed),
                .request_id = message.request_id,
                .status = @backingInt(Result.full),
            });
        },
        else => {},
    }
}

fn handleReplicator(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind == @backingInt(Command.copy_block)) {
        context.data(State).copy_commands_issued += 1;
    }
}

fn handleSettlement(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind == @backingInt(Command.usage_receipt)) {
        context.data(State).receipts_batched += 1;
    }
}

test "Expansion services execute as Revolution RutineSets inside rt.Runtime" {
    const client_ep: rt.Endpoint = 1;
    const TestState = extern struct {
        exp: State = .{},
        last_source_cluster: u32 = 0,
        last_placed_cluster: u32 = 0,
    };

    const S = struct {
        fn handleClient(ctx: rt.Context, msg: rt.Message) rt.Error!void {
            const ts = ctx.data(TestState);
            if (msg.kind == @backingInt(Command.block_sources) and msg.status == @backingInt(Result.ok)) {
                ts.last_source_cluster = msg.aux;
            } else if (msg.kind == @backingInt(Command.workload_placed) and msg.status == @backingInt(Result.ok)) {
                ts.last_placed_cluster = msg.aux;
            }
        }
    };

    const sets = services ++ [_]rt.RutineSet{
        .{ .id = client_ep, .autostart = true, .routines = &.{.{ .endpoint = client_ep, .handle = S.handleClient }} },
    };

    var runtime: rt.Runtime = .{};
    var ts: TestState = .{};
    try runtime.init(&sets, isolation, &ts);

    const client_routine = runtime.findRoutine(client_ep).?;
    const ctx: rt.Context = .{ .runtime = &runtime, .routine = client_routine };

    // Register cluster 7 with 4000 CPU millis, register block 101 on cluster 7.
    try ctx.send(.{ .target = @backingInt(Service.scheduler), .kind = @backingInt(Command.register_cluster), .aux = 7, .connection_id = 4000 });
    try ctx.send(.{ .target = @backingInt(Service.directory), .kind = @backingInt(Command.register_block), .aux = 101, .connection_id = 7 });

    // Query block 3 times -> triggers replicator copy command on 3rd request.
    for (0..3) |i| {
        try ctx.send(.{ .target = @backingInt(Service.directory), .kind = @backingInt(Command.locate_block), .request_id = @intCast(i + 1), .aux = 101 });
    }
    // Schedule workload -> places on cluster 7 and emits usage receipt to settlement routine.
    try ctx.send(.{ .target = @backingInt(Service.scheduler), .kind = @backingInt(Command.schedule_workload), .request_id = 9, .connection_id = 1000 });

    for (0..8) |_| try runtime.tick();

    try std.testing.expectEqual(@as(u32, 7), ts.last_source_cluster);
    try std.testing.expectEqual(@as(u32, 7), ts.last_placed_cluster);
    try std.testing.expectEqual(@as(u32, 1), ts.exp.copy_commands_issued);
    try std.testing.expectEqual(@as(u32, 1), ts.exp.receipts_batched);
}
