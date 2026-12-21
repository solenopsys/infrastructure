const std = @import("std");
const vsr = @import("vsr");
const tb = @import("vsr-tigerbeetle");
const Storage = tb.StorageType(vsr.io.IO);
const StateMachine = tb.StateMachineType(Storage);
const SnapshotBackend = tb.SnapshotBackendType(StateMachine);
const MessagePool = vsr.message_pool.MessagePool;
const Message = MessagePool.Message;
const TestTransport = struct {
    pub const Options = struct {};
    pool: *MessagePool,

    pub fn get_message(self: *@This(), comptime command: ?vsr.Command) MessagePool.GetMessageType(command) {
        return self.pool.get_message(command);
    }

    pub fn unref(self: *@This(), message: anytype) void {
        self.pool.unref(message);
    }

    pub fn send_message_to_replica(_: *@This(), _: u8, _: *Message) void {}
    pub fn send_message_to_client(_: *@This(), _: u128, _: *Message) void {}
    pub fn resume_needed(_: *@This()) bool {
        return false;
    }
    pub fn resume_receive(_: *@This()) void {}
    pub fn tick(_: *@This()) void {}
    pub fn trace_gauge(_: *@This()) void {}
    pub fn shutdown(_: *@This()) void {}
    pub fn shutdown_complete(_: *const @This()) bool {
        return true;
    }
    pub fn deinit(_: *@This(), _: std.mem.Allocator) void {}
};
const AOF = tb.aof.AOFType(vsr.io.IO);
const Replica = vsr.ReplicaType(
    StateMachine,
    SnapshotBackend,
    TestTransport,
    Storage,
    AOF,
    vsr.durable_log.TigerBeetleStorageType,
    vsr.durable_log.JournalType,
    tb.Checkpoint,
);
const ApplicationStateMachine = vsr.application_state_machine.Type(
    vsr.constants.vsr_operations_reserved,
    @backingInt(tb.Operation.application),
    vsr.constants.message_body_size_max,
    vsr.constants.cache_line_size,
);
const ApplicationSnapshotBackend = vsr.application_snapshot.Type(
    ApplicationStateMachine,
    Storage,
    vsr.ApplicationCheckpoint,
);
comptime {
    if (ApplicationSnapshotBackend.has_tables) @compileError("application snapshots must not use table transfer");
    if (ApplicationSnapshotBackend.TableInfo != void) @compileError("application snapshots expose TigerBeetle table metadata");
}
const ApplicationReplica = vsr.ReplicaType(
    ApplicationStateMachine,
    ApplicationSnapshotBackend,
    TestTransport,
    Storage,
    AOF,
    vsr.durable_log.TigerBeetleStorageType,
    vsr.durable_log.JournalType,
    vsr.ApplicationCheckpoint,
);

export fn typecheck_snapshot_boundary() void {
    var state_machine: StateMachine = undefined;
    var iterator: SnapshotBackend.TableIterator = .{};
    const table: SnapshotBackend.TableInfo = undefined;
    _ = SnapshotBackend.table_next(&state_machine, &iterator);
    _ = SnapshotBackend.contains_table(&state_machine, &table);
    _ = SnapshotBackend.checkpoint_metadata(&state_machine);
    _ = SnapshotBackend.backend_opened(&state_machine);
    _ = SnapshotBackend.block_counts(&state_machine).total();
    _ = SnapshotBackend.backend_resources_free(&state_machine);
    _ = SnapshotBackend.snapshot_stash_blocks_count();
    _ = SnapshotBackend.scan_stash_blocks_count();
    _ = SnapshotBackend.repair_table_value_blocks_max();
    _ = SnapshotBackend.table_level_count();
    _ = SnapshotBackend.blocks_released_before_checkpoint_durable_max();
    var grid: tb.GridType(Storage) = undefined;
    _ = SnapshotBackend.init_scrubber(&state_machine, &grid, std.heap.page_allocator, undefined) catch unreachable;
}

export fn typecheck_replica_snapshot_boundary() void {
    var replica: Replica = undefined;
    replica.assert_free_set_consistent();
    replica.tick();
}

export fn typecheck_application_restore_boundary() void {
    var state_machine: StateMachine = undefined;
    state_machine.restore_application_through(42);
}

export fn typecheck_application_replica() void {
    var replica: ApplicationReplica = undefined;
    replica.tick();
    var state_machine: ApplicationStateMachine = undefined;
    var grid: vsr.GridTypeWithTableInfoAndCheckpoint(Storage, false, vsr.GridTableReference, void, vsr.ApplicationCheckpoint) = undefined;
    _ = ApplicationSnapshotBackend.init_scrubber(
        &state_machine,
        &grid,
        std.heap.page_allocator,
        undefined,
    ) catch unreachable;
}
