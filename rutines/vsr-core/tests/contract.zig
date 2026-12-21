//! The same scenarios are called with each engine's adapter.
const std = @import("std");
const allocator = std.testing.allocator;

pub fn failover(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    const first = try h.submit('a');
    try h.waitApplied(1);
    const primary = h.primary();
    h.stop(primary);
    const second = try h.submit('b');
    try std.testing.expect(second > first);
    try h.waitApplied(2);
    try h.start(primary, false);
    try h.waitApplied(2);
    for (0..3) |i| try std.testing.expectEqualStrings("ab", h.values(i));
    for (0..3) |i| h.stop(i);
    for (0..3) |i| try h.start(i, false);
    try h.waitApplied(2);
    for (0..3) |i| try std.testing.expectEqualStrings("ab", h.values(i));
}

pub fn minority(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    _ = try h.submit('a');
    try h.waitApplied(1);
    const primary = h.primary();
    for (0..3) |i| if (i != primary) {
        h.stop(i);
    };
    try std.testing.expectError(error.CommitTimeout, h.submit('b'));
    try std.testing.expectEqualStrings("a", h.values(primary));
}

pub fn catchup(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    const offline = (h.primary() + 1) % 3;
    h.stop(offline);
    const a = try h.submit('a');
    const b = try h.submit('b');
    const c = try h.submit('c');
    try std.testing.expect(a < b and b < c);
    try h.waitApplied(3);
    try h.start(offline, false);
    try h.waitApplied(3);
    for (0..3) |i| try std.testing.expectEqualStrings("abc", h.values(i));
}

pub fn disorder(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    h.disorderNetwork();
    const a = try h.submit('a');
    const b = try h.submit('b');
    const c = try h.submit('c');
    try std.testing.expect(a < b and b < c);
    try h.waitApplied(3);
    for (0..3) |i| try std.testing.expectEqualStrings("abc", h.values(i));
}

pub fn loss(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    h.losePackets();
    const a = try h.submit('a');
    const b = try h.submit('b');
    try std.testing.expect(a < b);
    try h.waitApplied(2);
    for (0..3) |i| try std.testing.expectEqualStrings("ab", h.values(i));
}

pub fn lostReply(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    _ = try h.submit('a');
    try h.waitApplied(1);
    try h.dropNextReply();
    _ = try h.submit('b');
    try std.testing.expect(h.replyWasDropped());
    try h.waitApplied(2);
    for (0..3) |i| try std.testing.expectEqualStrings("ab", h.values(i));
}

pub fn partition(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    const first = try h.submit('a');
    try h.waitApplied(1);
    const old_primary = h.primary();
    try h.isolate(old_primary);
    const second = try h.submit('b');
    try std.testing.expect(second > first);
    try std.testing.expectEqualStrings("a", h.values(old_primary));
    h.heal();
    try h.waitApplied(2);
    for (0..3) |i| try std.testing.expectEqualStrings("ab", h.values(i));
}

pub fn rejected(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    try std.testing.expectEqual(0, try h.submitBytes("invalid"));
    for (0..3) |i| try std.testing.expectEqualStrings("", h.values(i));
    try std.testing.expect(try h.submit('a') > 0);
    try h.waitApplied(1);
    for (0..3) |i| try std.testing.expectEqualStrings("a", h.values(i));
}

pub fn retryFailover(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    _ = try h.submit('a');
    try h.waitApplied(1);
    h.dropReplyAndStopLeader();
    _ = try h.submit('b');
    const old_leader = h.stoppedLeader();
    try h.waitApplied(2);
    try h.start(old_leader, false);
    try h.waitApplied(2);
    for (0..3) |i| try std.testing.expectEqualStrings("ab", h.values(i));
}

pub fn rollingRestart(comptime Harness: type) !void {
    const h = try allocator.create(Harness);
    defer allocator.destroy(h);
    try h.init();
    defer h.deinit();
    const ops = [_]u8{ 'a', 'b', 'c', 'd' };
    var prev: u64 = 0;
    for (ops, 0..) |value, idx| {
        const op = try h.submit(value);
        try std.testing.expect(op > prev);
        prev = op;
        try h.waitApplied(idx + 1);
        if (idx < 3) {
            h.stop(idx);
            try h.start(idx, false);
            try h.waitApplied(idx + 1);
        }
    }
    for (0..3) |i| h.stop(i);
    for (0..3) |i| try h.start(i, false);
    try h.waitApplied(ops.len);
    for (0..3) |i| try std.testing.expectEqualStrings("abcd", h.values(i));
}
