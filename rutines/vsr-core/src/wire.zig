//! Bounded frames for the host-provided transport; frame buffers are borrowed.
const std = @import("std");
const c = @import("consensus.zig");
const wal = @import("journal.zig");

pub const header_size = 48;
pub const frame_size_max = header_size + wal.payload_max - 1;
const magic = "VSR1";

pub fn encode(message: c.Message, buffer: []u8) ![]const u8 {
    if (buffer.len < header_size) return error.BufferTooSmall;
    @memset(buffer[0..header_size], 0);
    @memcpy(buffer[0..4], magic);
    const term = switch (message) {
        inline else => |v| v.term,
    };
    std.mem.writeInt(u64, buffer[8..16], term, .little);
    var payload: []const u8 = &.{};
    switch (message) {
        .vote => |m| {
            buffer[4] = 1;
            std.mem.writeInt(u64, buffer[16..24], m.last_index, .little);
            std.mem.writeInt(u64, buffer[24..32], m.last_term, .little);
        },
        .vote_result => |m| {
            buffer[4] = 2;
            buffer[5] = @intFromBool(m.granted);
        },
        .append => |m| {
            buffer[4] = 3;
            std.mem.writeInt(u64, buffer[16..24], m.previous, .little);
            std.mem.writeInt(u64, buffer[24..32], m.previous_term, .little);
            std.mem.writeInt(u64, buffer[32..40], m.commit, .little);
            if (m.entry) |entry| {
                buffer[5] = 1;
                std.mem.writeInt(u64, buffer[40..48], entry.term, .little);
                payload = entry.command;
            }
        },
        .append_result => |m| {
            buffer[4] = 4;
            buffer[5] = @intFromBool(m.success);
            std.mem.writeInt(u64, buffer[16..24], m.index, .little);
            std.mem.writeInt(u64, buffer[24..32], m.previous, .little);
        },
        .snapshot => |m| {
            buffer[4] = 5;
            std.mem.writeInt(u64, buffer[16..24], m.last_index, .little);
            std.mem.writeInt(u64, buffer[24..32], m.last_term, .little);
            payload = m.data;
        },
        .snapshot_result => |m| {
            buffer[4] = 6;
            buffer[5] = @intFromBool(m.success);
            std.mem.writeInt(u64, buffer[16..24], m.index, .little);
        },
    }
    if (payload.len > wal.payload_max - 1) return error.FrameTooLarge;
    if (buffer.len - header_size < payload.len) return error.BufferTooSmall;
    @memcpy(buffer[header_size..][0..payload.len], payload);
    return buffer[0 .. header_size + payload.len];
}

pub fn decode(frame: []const u8) !c.Message {
    if (frame.len < header_size or frame.len > frame_size_max or !std.mem.eql(u8, frame[0..4], magic) or frame[5] > 1 or frame[6] != 0 or frame[7] != 0) return error.InvalidFrame;
    const term = std.mem.readInt(u64, frame[8..16], .little);
    if (term == 0) return error.InvalidFrame;
    const a = std.mem.readInt(u64, frame[16..24], .little);
    const b = std.mem.readInt(u64, frame[24..32], .little);
    const d = std.mem.readInt(u64, frame[32..40], .little);
    const e = std.mem.readInt(u64, frame[40..48], .little);
    return switch (frame[4]) {
        1 => if (frame.len == header_size and frame[5] == 0 and d == 0 and e == 0) .{ .vote = .{ .term = term, .last_index = a, .last_term = b } } else error.InvalidFrame,
        2 => if (frame.len == header_size and a == 0 and b == 0 and d == 0 and e == 0) .{ .vote_result = .{ .term = term, .granted = frame[5] == 1 } } else error.InvalidFrame,
        3 => if ((frame[5] == 1 and e > 0) or (frame[5] == 0 and e == 0 and frame.len == header_size)) .{ .append = .{ .term = term, .previous = a, .previous_term = b, .commit = d, .entry = if (frame[5] == 1) .{ .term = e, .command = frame[header_size..] } else null } } else error.InvalidFrame,
        4 => if (frame.len == header_size and d == 0 and e == 0) .{ .append_result = .{ .term = term, .success = frame[5] == 1, .index = a, .previous = b } } else error.InvalidFrame,
        5 => if (frame[5] == 0 and a > 0 and b > 0 and d == 0 and e == 0) .{ .snapshot = .{ .term = term, .last_index = a, .last_term = b, .data = frame[header_size..] } } else error.InvalidFrame,
        6 => if (frame.len == header_size and b == 0 and d == 0 and e == 0) .{ .snapshot_result = .{ .term = term, .success = frame[5] == 1, .index = a } } else error.InvalidFrame,
        else => error.InvalidFrame,
    };
}

test "frames preserve entries, snapshots and reject malformed data" {
    var buffer: [frame_size_max]u8 = undefined;
    const bytes = try encode(.{ .append = .{ .term = 3, .previous = 5, .previous_term = 2, .commit = 4, .entry = .{ .term = 3, .command = "hello" } } }, &buffer);
    const message = try decode(bytes);
    try std.testing.expectEqual(5, message.append.previous);
    try std.testing.expectEqualStrings("hello", message.append.entry.?.command);
    const snap_bytes = try encode(.{ .snapshot = .{ .term = 4, .last_index = 10, .last_term = 3, .data = "root-hash" } }, &buffer);
    const snap = try decode(snap_bytes);
    try std.testing.expectEqual(10, snap.snapshot.last_index);
    try std.testing.expectEqualStrings("root-hash", snap.snapshot.data);
    buffer[6] = 1;
    try std.testing.expectError(error.InvalidFrame, decode(snap_bytes));
}
