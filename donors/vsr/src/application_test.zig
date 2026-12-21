const std = @import("std");
const application = @import("application.zig");

const ApplyProbe = struct {
    expected_payload: []const u8,
    last_operation: ?u64 = null,
    last_payload: ?[]const u8 = null,
    result: bool = true,
};

fn apply_probe(context: ?*anyopaque, operation: u64, payload: []const u8) bool {
    const probe: *ApplyProbe = @ptrCast(@alignCast(context.?));
    probe.last_operation = operation;
    probe.last_payload = payload;
    std.debug.assert(std.mem.eql(u8, payload, probe.expected_payload));
    return probe.result;
}

const RestoreProbe = struct {
    required_operation: ?u64 = null,
};

fn restore_probe(context: ?*anyopaque, required_operation: u64) void {
    const probe: *RestoreProbe = @ptrCast(@alignCast(context.?));
    probe.required_operation = required_operation;
}

test "application apply forwards committed operation and payload" {
    var probe = ApplyProbe{ .expected_payload = "lmdbx transaction" };
    const machine: application.StateMachine = .{
        .context = &probe,
        .apply = apply_probe,
    };

    try std.testing.expect(machine.apply_committed(73, probe.expected_payload));
    try std.testing.expectEqual(@as(u64, 73), machine.committed_operation(73, probe.expected_payload));
    try std.testing.expectEqual(@as(?u64, 73), probe.last_operation);
    try std.testing.expectEqualStrings(probe.expected_payload, probe.last_payload.?);
}

test "application apply preserves deterministic negative result" {
    var probe = ApplyProbe{ .expected_payload = "rejected command", .result = false };
    const machine: application.StateMachine = .{ .context = &probe, .apply = apply_probe };

    try std.testing.expect(!machine.apply_committed(8, probe.expected_payload));
    try std.testing.expectEqual(@as(u64, 0), machine.committed_operation(8, probe.expected_payload));
    try std.testing.expectEqual(@as(?u64, 8), probe.last_operation);
}

test "application restore uses its independent context and commit watermark" {
    var apply_state = ApplyProbe{ .expected_payload = "unused" };
    var restore_state = RestoreProbe{};
    const machine: application.StateMachine = .{
        .context = &apply_state,
        .apply = apply_probe,
        .recovery_context = &restore_state,
        .restore_through = restore_probe,
    };

    machine.restore_committed(4096);
    try std.testing.expectEqual(@as(?u64, 4096), restore_state.required_operation);
    try std.testing.expectEqual(@as(?u64, null), apply_state.last_operation);
}

test "application without a callback rejects the command" {
    const machine: application.StateMachine = .{};
    try std.testing.expect(!machine.apply_committed(1, "command"));
}

test "application without restore work accepts the installed watermark" {
    const machine: application.StateMachine = .{};
    machine.restore_committed(100);
}
