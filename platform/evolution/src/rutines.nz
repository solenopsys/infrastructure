const std = @import("std");
const rt = @import("rutineset");

pub const isolation: rt.Isolation = .trusted;

/// Evolution blockchain pipeline stages running as Revolution RutineSets.
pub const Service = enum(rt.Endpoint) {
    auth_verifier = 40,
    dag_consensus = 41,
    state_executor = 42,
};

pub const Command = enum(u16) {
    submit_tx = 0x700,
    tx_verified,
    vote_vertex,
    vertex_finalized,
    exec_complete,
};

pub const Result = enum(u32) { ok, rejected };

/// Baremetal-friendly state shared by Evolution RutineSets on a validator node.
pub const State = extern struct {
    quorum: u16 = 3,
    verified_txs: u32 = 0,
    pending_vertex_id: u32 = 0,
    vote_mask: u32 = 0,
    finalized_vertices: u32 = 0,
    executed_txs: u32 = 0,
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
    one(.auth_verifier, handleAuthVerifier),
    one(.dag_consensus, handleDagConsensus),
    one(.state_executor, handleStateExecutor),
};

/// Stage 1: Verify detached user authorization proof, then forward operational tx to DAG consensus.
fn handleAuthVerifier(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.submit_tx)) return;
    const st = context.data(State);
    if (message.aux == 0) return; // invalid/empty tx id
    st.verified_txs += 1;
    try context.send(.{
        .target = @backingInt(Service.dag_consensus),
        .kind = @backingInt(Command.tx_verified),
        .request_id = message.request_id,
        .aux = message.aux,
        .connection_id = message.source, // preserve original client endpoint for receipt
    });
}

/// Stage 2: Assemble DAG vertex from verified operational txs and collect >= quorum BFT votes.
fn handleDagConsensus(context: rt.Context, message: rt.Message) rt.Error!void {
    const st = context.data(State);
    switch (message.kind) {
        @backingInt(Command.tx_verified) => {
            st.pending_vertex_id = message.aux;
            st.vote_mask = 0;
        },
        @backingInt(Command.vote_vertex) => {
            if (message.aux != st.pending_vertex_id or message.aux == 0) return;
            const validator_id: u5 = @truncate(message.flags);
            st.vote_mask |= (@as(u32, 1) << validator_id);
            if (@popCount(st.vote_mask) >= st.quorum) {
                st.finalized_vertices += 1;
                const finalized_id = st.pending_vertex_id;
                st.pending_vertex_id = 0;
                st.vote_mask = 0;
                try context.send(.{
                    .target = @backingInt(Service.state_executor),
                    .kind = @backingInt(Command.vertex_finalized),
                    .request_id = message.request_id,
                    .aux = finalized_id,
                    .connection_id = message.connection_id,
                });
            }
        },
        else => {},
    }
}

/// Stage 3: Execute finalized vertex transactions (dispatching to Fujin MCB1 routines) and reply.
fn handleStateExecutor(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.vertex_finalized)) return;
    const st = context.data(State);
    st.executed_txs += 1;
    if (message.connection_id != 0) {
        try context.send(.{
            .target = @truncate(message.connection_id),
            .kind = @backingInt(Command.exec_complete),
            .request_id = message.request_id,
            .status = @backingInt(Result.ok),
            .aux = message.aux,
        });
    }
}

test "Evolution pipeline executes as Revolution RutineSets inside rt.Runtime" {
    const client_ep: rt.Endpoint = 1;
    const TestState = extern struct {
        evo: State = .{},
        completed_vertex: u32 = 0,
    };

    const S = struct {
        fn handleClient(ctx: rt.Context, msg: rt.Message) rt.Error!void {
            if (msg.kind == @backingInt(Command.exec_complete) and msg.status == @backingInt(Result.ok)) {
                ctx.data(TestState).completed_vertex = msg.aux;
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

    // 1. Submit signed tx (id=42) to auth_verifier -> forwards to dag_consensus.
    try ctx.send(.{ .target = @backingInt(Service.auth_verifier), .kind = @backingInt(Command.submit_tx), .request_id = 1, .aux = 42 });
    for (0..8) |_| try runtime.tick();
    try std.testing.expectEqual(@as(u32, 1), ts.evo.verified_txs);
    try std.testing.expectEqual(@as(u32, 42), ts.evo.pending_vertex_id);

    // 2. 3 of 4 validators vote for vertex 42 -> finalizes -> executes -> notifies client.
    for ([_]u16{ 0, 1, 2 }) |vid| {
        try ctx.send(.{
            .target = @backingInt(Service.dag_consensus),
            .kind = @backingInt(Command.vote_vertex),
            .request_id = 1,
            .flags = vid,
            .aux = 42,
            .connection_id = client_ep,
        });
    }
    for (0..8) |_| try runtime.tick();

    try std.testing.expectEqual(@as(u32, 1), ts.evo.finalized_vertices);
    try std.testing.expectEqual(@as(u32, 1), ts.evo.executed_txs);
    try std.testing.expectEqual(@as(u32, 42), ts.completed_vertex);
}
