//! WT gossip publication message, encoded with the local Cap'n Proto schema.

const std = @import("std");
const capnp = @import("../../primitives/capnp.zig");
const schema = @import("../../schema/generated.zig");
const errors = @import("../../primitives/errors.zig");
const lim = @import("wire_limits.zig");

pub const Error = errors.GossipsubError || capnp.Error;

pub const MessageView = struct {
    from: ?[]const u8 = null,
    data: ?[]const u8 = null,
    seqno: ?[]const u8 = null,
    topic: ?[]const u8 = null,
    signature: ?[]const u8 = null,
    key: ?[]const u8 = null,
};

pub const MessageOwned = struct {
    from: ?[]u8 = null,
    data: ?[]u8 = null,
    seqno: ?[]u8 = null,
    topic: ?[]u8 = null,
    signature: ?[]u8 = null,
    key: ?[]u8 = null,

    pub fn deinit(self: *MessageOwned, allocator: std.mem.Allocator) void {
        if (self.from) |x| allocator.free(x);
        if (self.data) |x| allocator.free(x);
        if (self.seqno) |x| allocator.free(x);
        if (self.topic) |x| allocator.free(x);
        if (self.signature) |x| allocator.free(x);
        if (self.key) |x| allocator.free(x);
        self.* = .{};
    }
};

fn checkOpt(max: usize, value: ?[]const u8) Error!void {
    if (value) |bytes| if (bytes.len > max) return error.PayloadTooLarge;
}

pub fn encode(allocator: std.mem.Allocator, msg: MessageView) (Error || std.mem.Allocator.Error)![]u8 {
    try checkOpt(lim.max_gossip_message_from_bytes, msg.from);
    try checkOpt(lim.max_gossip_message_data_bytes, msg.data);
    try checkOpt(lim.max_gossip_message_seqno_bytes, msg.seqno);
    try checkOpt(lim.max_gossip_message_topic_bytes, msg.topic);
    try checkOpt(lim.max_gossip_message_signature_bytes, msg.signature);
    try checkOpt(lim.max_gossip_message_key_bytes, msg.key);
    var out = try capnp.Builder.init(allocator, schema.GossipMessage.data_words, schema.GossipMessage.pointer_words);
    defer out.deinit();
    const root = out.root();
    if (msg.from) |value| try out.setData(root, 0, value);
    if (msg.data) |value| try out.setData(root, 1, value);
    if (msg.seqno) |value| try out.setData(root, 2, value);
    if (msg.topic) |value| try out.setText(root, 3, value);
    if (msg.signature) |value| try out.setData(root, 4, value);
    if (msg.key) |value| try out.setData(root, 5, value);
    const bytes = try out.finish();
    if (bytes.len > lim.max_gossip_message_wire_bytes) {
        allocator.free(bytes);
        return error.PayloadTooLarge;
    }
    return bytes;
}

fn duplicateLimited(allocator: std.mem.Allocator, value: ?[]const u8, max: usize) (Error || std.mem.Allocator.Error)!?[]u8 {
    if (value) |bytes| {
        if (bytes.len > max) return error.PayloadTooLarge;
        return try allocator.dupe(u8, bytes);
    }
    return null;
}

pub fn decode(allocator: std.mem.Allocator, wire: []const u8) (Error || std.mem.Allocator.Error)!MessageOwned {
    if (wire.len > lim.max_gossip_message_wire_bytes) return error.PayloadTooLarge;
    var input = try capnp.Reader.init(wire);
    const root = try input.root();
    var out: MessageOwned = .{};
    errdefer out.deinit(allocator);
    out.from = try duplicateLimited(allocator, try input.getData(root, 0), lim.max_gossip_message_from_bytes);
    out.data = try duplicateLimited(allocator, try input.getData(root, 1), lim.max_gossip_message_data_bytes);
    out.seqno = try duplicateLimited(allocator, try input.getData(root, 2), lim.max_gossip_message_seqno_bytes);
    out.topic = try duplicateLimited(allocator, try input.getText(root, 3), lim.max_gossip_message_topic_bytes);
    out.signature = try duplicateLimited(allocator, try input.getData(root, 4), lim.max_gossip_message_signature_bytes);
    out.key = try duplicateLimited(allocator, try input.getData(root, 5), lim.max_gossip_message_key_bytes);
    return out;
}

test "gossip Cap'n Proto message round trip" {
    const a = std.testing.allocator;
    const wire = try encode(a, .{ .topic = "blocks", .data = &.{ 1, 2, 3, 4 } });
    defer a.free(wire);
    var got = try decode(a, wire);
    defer got.deinit(a);
    try std.testing.expectEqualStrings("blocks", got.topic.?);
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4 }, got.data.?);
}

test "gossip message payload size limit" {
    const a = std.testing.allocator;
    const too_large = try a.alloc(u8, lim.max_gossip_message_data_bytes + 1);
    defer a.free(too_large);
    try std.testing.expectError(error.PayloadTooLarge, encode(a, .{ .data = too_large }));
}
