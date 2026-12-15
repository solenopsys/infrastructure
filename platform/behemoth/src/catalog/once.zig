//! One receipt per caller operation. The caller supplies the canonical command
//! bytes, including principal and every parameter that can affect the result.
const std = @import("std");
const catalog = @import("catalog.zig");
const Error = @import("../errors.zig").Error;
pub const Apply = *const fn (*catalog.Transaction, []const u8) Error!u64;

pub fn execute(cat: *catalog.Catalog, scope: catalog.Scope, ledger: []const u8, operation: []const u8, command: []const u8, apply: Apply) Error!u64 {
    if (operation.len == 0 or command.len == 0) return error.InvalidValue;
    var tx = try cat.begin(scope);
    defer tx.deinit();
    var receipts = try tx.kv(ledger);
    const a = cat.store.allocator;
    var record: [40]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(command, record[0..32], .{});
    if (try receipts.get(a, operation)) |old| {
        defer a.free(old);
        if (old.len != record.len) return error.BadFormat;
        if (!std.mem.eql(u8, old[0..32], record[0..32])) return error.Conflict;
        return std.mem.readInt(u64, old[32..40], .little);
    }
    const outcome = try apply(&tx, command);
    std.mem.writeInt(u64, record[32..], outcome, .little);
    try receipts.put(operation, &record);
    try tx.stageKV(ledger, receipts);
    _ = try tx.commit();
    return outcome;
}

test "lost reply, operation id collision and rollback before receipt" {
    const db = @import("../root.zig");
    var store = db.Store.init(std.testing.allocator);
    defer store.deinit();
    var cat = try db.Catalog.create(&store, null);
    const scope = catalog.Scope{ .tenant = "t", .module = "m", .store = "s" };
    var setup = try cat.begin(scope);
    defer setup.deinit();
    _ = try setup.createKV("ops", .{});
    _ = try setup.createKV("votes", .{});
    const before = try setup.commit();
    const op = struct {
        fn run(tx: *catalog.Transaction, cmd: []const u8) Error!u64 {
            var votes = try tx.kv("votes");
            try votes.put("ticket", "member");
            try tx.stageKV("votes", votes);
            if (cmd[0] == 0) return error.StorageFailure;
            return 7;
        }
    }.run;
    try std.testing.expectError(error.StorageFailure, execute(&cat, scope, "ops", "1", "\x00", op));
    try std.testing.expectEqual(before, cat.snapshot);
    try std.testing.expectEqual(7, try execute(&cat, scope, "ops", "1", "yes", op));
    const after = cat.snapshot;
    try std.testing.expectEqual(7, try execute(&cat, scope, "ops", "1", "yes", op));
    try std.testing.expectEqual(after, cat.snapshot);
    try std.testing.expectError(error.Conflict, execute(&cat, scope, "ops", "1", "no", op));
}
