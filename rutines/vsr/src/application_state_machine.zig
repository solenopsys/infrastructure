//! State-machine adapter for applications that replicate opaque commands.
//!
//! The application owns its durable database and snapshot format. This state
//! machine contributes only deterministic command validation, ordering, and
//! reply bytes to the VSR replica.
const std = @import("std");
const application = @import("application.zig");

pub fn Type(
    comptime vsr_operations_reserved: u8,
    comptime application_operation_id: u8,
    comptime message_body_size_max: usize,
    comptime cache_line_size: usize,
) type {
    std.debug.assert(application_operation_id > vsr_operations_reserved);

    const StateMachineOperation = enum(u8) {
        pulse = vsr_operations_reserved,
        application = application_operation_id,

        pub fn from_vsr(operation: anytype) ?@This() {
            return switch (@backingInt(operation)) {
                4 => .pulse,
                application_operation_id => .application,
                else => null,
            };
        }
    };

    return struct {
        const StateMachine = @This();

        pub const Operation = StateMachineOperation;
        pub const operation_timing = false;
        pub const Options = struct {
            batch_size_limit: u32,
            application: application.StateMachine = .{},
        };

        application_state_machine: application.StateMachine = .{},
        batch_size_limit: u32 = @intCast(message_body_size_max),
        prefetch_timestamp: u64 = 0,
        prepare_timestamp: u64 = 0,
        commit_timestamp: u64 = 0,

        pub fn init(
            self: *StateMachine,
            allocator: std.mem.Allocator,
            time: anytype,
            options: Options,
        ) !void {
            _ = allocator;
            _ = time;
            std.debug.assert(options.batch_size_limit > 0);
            std.debug.assert(options.batch_size_limit <= message_body_size_max);
            self.* = .{
                .application_state_machine = options.application,
                .batch_size_limit = options.batch_size_limit,
            };
        }

        pub fn deinit(_: *StateMachine, _: std.mem.Allocator) void {}

        pub fn reset(self: *StateMachine) void {
            self.prefetch_timestamp = 0;
            self.prepare_timestamp = 0;
            self.commit_timestamp = 0;
        }

        pub fn open(self: *StateMachine, callback: *const fn (*StateMachine) void) void {
            callback(self);
        }

        pub fn restore_application_through(self: *StateMachine, operation: u64) void {
            self.application_state_machine.restore_committed(operation);
        }

        pub fn input_valid(
            self: *const StateMachine,
            operation: Operation,
            body: []align(cache_line_size) const u8,
        ) bool {
            if (body.len > self.batch_size_limit) return false;
            return switch (operation) {
                .pulse => body.len == 0,
                .application => self.application_state_machine.apply != null and body.len > 0,
            };
        }

        pub fn prepare(
            self: *StateMachine,
            operation: Operation,
            body: []align(cache_line_size) const u8,
        ) void {
            std.debug.assert(self.input_valid(operation, body));
            self.prepare_timestamp = @max(self.prepare_timestamp, self.commit_timestamp) + 1;
        }

        pub fn pulse_needed(_: *const StateMachine, _: u64) bool {
            return false;
        }

        pub fn prefetch(
            self: *StateMachine,
            callback: *const fn (*StateMachine) void,
            op: u64,
            snapshot: u64,
            operation: Operation,
            body: []align(cache_line_size) const u8,
        ) void {
            std.debug.assert(op > 0 and op <= snapshot);
            std.debug.assert(self.input_valid(operation, body));
            self.prefetch_timestamp = self.prepare_timestamp;
            callback(self);
        }

        pub fn commit(
            self: *StateMachine,
            client: u128,
            op: u64,
            timestamp: u64,
            operation: Operation,
            body: []align(cache_line_size) const u8,
            output: *align(cache_line_size) [message_body_size_max]u8,
        ) usize {
            std.debug.assert(op > 0);
            std.debug.assert(timestamp > self.commit_timestamp);
            std.debug.assert(self.input_valid(operation, body));

            return switch (operation) {
                .pulse => blk: {
                    std.debug.assert(client == 0);
                    break :blk 0;
                },
                .application => blk: {
                    const result = self.application_state_machine.committed_operation(op, body);
                    std.mem.writeInt(u64, output[0..@sizeOf(u64)], result, .little);
                    break :blk @sizeOf(u64);
                },
            };
        }

        pub fn compact(
            self: *StateMachine,
            callback: *const fn (*StateMachine) void,
            _: u64,
        ) void {
            callback(self);
        }

        pub fn checkpoint(
            self: *StateMachine,
            callback: *const fn (*StateMachine) void,
        ) void {
            callback(self);
        }
    };
}

const TestStateMachine = Type(128, 148, 256, 8);

const TestVsrOperation = enum(u8) {
    pulse = 4,
    application = 148,
    unsupported = 99,
};

const ApplyProbe = struct {
    operation: ?u64 = null,
    payload: ?[]const u8 = null,
    result: bool = true,
};

const RestoreProbe = struct { watermark: ?u64 = null };

fn apply_probe(context: ?*anyopaque, operation: u64, payload: []const u8) bool {
    const probe: *ApplyProbe = @ptrCast(@alignCast(context.?));
    probe.operation = operation;
    probe.payload = payload;
    return probe.result;
}

fn restore_probe(context: ?*anyopaque, watermark: u64) void {
    const probe: *RestoreProbe = @ptrCast(@alignCast(context.?));
    probe.watermark = watermark;
}

test "application state machine maps VSR operation numbers explicitly" {
    try std.testing.expectEqual(
        TestStateMachine.Operation.pulse,
        TestStateMachine.Operation.from_vsr(TestVsrOperation.pulse).?,
    );
    try std.testing.expectEqual(
        TestStateMachine.Operation.application,
        TestStateMachine.Operation.from_vsr(TestVsrOperation.application).?,
    );
    try std.testing.expectEqual(
        @as(?TestStateMachine.Operation, null),
        TestStateMachine.Operation.from_vsr(TestVsrOperation.unsupported),
    );
}

test "application state machine commits opaque commands and encodes reply watermark" {
    var probe = ApplyProbe{};
    var machine: TestStateMachine = .{
        .application_state_machine = .{ .context = &probe, .apply = apply_probe },
    };
    var payload_storage: [7]u8 align(8) = .{ 'c', 'o', 'm', 'm', 'a', 'n', 'd' };
    const payload: []align(8) const u8 = payload_storage[0..];
    const empty: []align(8) const u8 = &.{};

    try std.testing.expect(machine.input_valid(.application, payload));
    try std.testing.expect(!machine.input_valid(.application, empty));
    machine.prepare(.application, payload);
    try std.testing.expectEqual(@as(u64, 1), machine.prepare_timestamp);

    var output: [256]u8 align(8) = undefined;
    const output_size = machine.commit(19, 42, 1, .application, payload, &output);
    try std.testing.expectEqual(@as(usize, @sizeOf(u64)), output_size);
    try std.testing.expectEqual(@as(u64, 42), std.mem.readInt(u64, output[0..8], .little));
    try std.testing.expectEqual(@as(?u64, 42), probe.operation);
    try std.testing.expectEqualStrings("command", probe.payload.?);
}

test "application state machine preserves rejection and restores its watermark" {
    var apply_probe_state = ApplyProbe{ .result = false };
    var restore_probe_state = RestoreProbe{};
    var machine: TestStateMachine = .{
        .application_state_machine = .{
            .context = &apply_probe_state,
            .apply = apply_probe,
            .recovery_context = &restore_probe_state,
            .restore_through = restore_probe,
        },
    };
    var payload_storage: [1]u8 align(8) = .{'x'};
    const payload: []align(8) const u8 = payload_storage[0..];
    var output: [256]u8 align(8) = undefined;

    const output_size = machine.commit(19, 7, 1, .application, payload, &output);
    try std.testing.expectEqual(@as(usize, @sizeOf(u64)), output_size);
    try std.testing.expectEqual(@as(u64, 0), std.mem.readInt(u64, output[0..8], .little));

    machine.restore_application_through(1000);
    try std.testing.expectEqual(@as(?u64, 1000), restore_probe_state.watermark);
}
