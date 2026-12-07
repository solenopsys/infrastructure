//! WT gossip RPC container. Nested items use their typed Cap'n Proto schemas.
const std = @import("std");
const capnp = @import("../../primitives/capnp.zig");
const schema = @import("../../schema/generated.zig");
const errors = @import("../../primitives/errors.zig");
const lim = @import("wire_limits.zig");
const message = @import("message.zig");

pub const Error = errors.GossipsubError || capnp.Error || error{MissingSubscribeFields};
const max_rpc_bytes = lim.max_rpc_length_delimited_bytes;
const max_control_bytes = lim.max_control_entry_bytes;
const max_subscriptions = lim.max_publishes_per_rpc;

fn makeRpc(a: std.mem.Allocator, subs: []const []const u8, pubs: []const []const u8, control: ?[]const u8) (Error || std.mem.Allocator.Error)![]u8 {
    var out = try capnp.Builder.init(a, schema.GossipRpc.data_words, schema.GossipRpc.pointer_words); defer out.deinit(); const root = out.root();
    try out.setDataList(root, 0, subs); try out.setDataList(root, 1, pubs); if (control) |bytes| try out.setData(root, 2, bytes);
    const bytes = try out.finish(); if (bytes.len > max_rpc_bytes) { a.free(bytes); return error.PayloadTooLarge; } return bytes;
}
fn emptyControl(a: std.mem.Allocator) (Error || std.mem.Allocator.Error)![]u8 { var out = try capnp.Builder.init(a, schema.GossipControl.data_words, schema.GossipControl.pointer_words); defer out.deinit(); return out.finish(); }
pub fn encodeEmptyControlRpc(a: std.mem.Allocator) (Error || std.mem.Allocator.Error)![]u8 { const control = try emptyControl(a); defer a.free(control); return makeRpc(a, &.{}, &.{}, control); }
pub fn encodeControlOnlyRpc(a: std.mem.Allocator, control_wire: []const u8) (Error || std.mem.Allocator.Error)![]u8 { if (control_wire.len > max_control_bytes) return error.PayloadTooLarge; return makeRpc(a, &.{}, &.{}, control_wire); }

fn encodeSubscription(a: std.mem.Allocator, topic: []const u8, subscribe: bool) (Error || std.mem.Allocator.Error)![]u8 {
    if (topic.len > lim.max_topic_str_bytes) return error.PayloadTooLarge;
    var out = try capnp.Builder.init(a, schema.GossipSubscription.data_words, schema.GossipSubscription.pointer_words); defer out.deinit(); const root = out.root(); out.setBool(root, 0, subscribe); try out.setText(root, 0, topic); return out.finish();
}
pub fn encodeSubscribe(a: std.mem.Allocator, topic: []const u8, subscribe: bool) (Error || std.mem.Allocator.Error)![]u8 { const item = try encodeSubscription(a, topic, subscribe); defer a.free(item); return makeRpc(a, &.{item}, &.{}, null); }
pub const SubscribeView = struct { subscribe: bool, topic: []u8 };

pub fn decodeSubscribes(a: std.mem.Allocator, bytes: []const u8) (Error || std.mem.Allocator.Error)![]SubscribeView {
    if (bytes.len > max_rpc_bytes) return error.PayloadTooLarge; var rpc = try capnp.Reader.init(bytes); const root = try rpc.root(); const encoded = try rpc.getDataListAlloc(a, root, 0); defer capnp.Reader.freeDataList(a, encoded);
    if (encoded.len > max_subscriptions) return error.PayloadTooLarge; const views = try a.alloc(SubscribeView, encoded.len); errdefer a.free(views); var initialized: usize = 0; errdefer for (views[0..initialized]) |v| a.free(v.topic);
    for (encoded, 0..) |item, i| { var input = try capnp.Reader.init(item); const sub = try input.root(); const topic = (try input.getText(sub, 0)) orelse return error.MissingSubscribeFields; if (topic.len > lim.max_topic_str_bytes) return error.PayloadTooLarge; views[i] = .{ .subscribe = try input.getBool(sub, 0), .topic = try a.dupe(u8, topic) }; initialized += 1; }
    return views;
}
pub fn freeSubscribeViews(a: std.mem.Allocator, views: []SubscribeView) void { for (views) |v| a.free(v.topic); a.free(views); }
pub fn deinitSubscribeView(a: std.mem.Allocator, view: *SubscribeView) void { a.free(view.topic); view.* = undefined; }
pub fn decodeFirstSubscribe(a: std.mem.Allocator, bytes: []const u8) (Error || std.mem.Allocator.Error)!?SubscribeView { const all = try decodeSubscribes(a, bytes); if (all.len == 0) { a.free(all); return null; } const first = all[0]; for (all[1..]) |v| a.free(v.topic); a.free(all); return first; }

pub fn decodeControlPayload(a: std.mem.Allocator, bytes: []const u8) (Error || std.mem.Allocator.Error)!?[]u8 { if (bytes.len > max_rpc_bytes) return error.PayloadTooLarge; var rpc = try capnp.Reader.init(bytes); const root = try rpc.root(); const control = try rpc.getData(root, 2) orelse return null; if (control.len > max_control_bytes) return error.PayloadTooLarge; return try a.dupe(u8, control); }

pub fn encodePublish(a: std.mem.Allocator, encoded_message: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    if (encoded_message.len > lim.max_gossip_message_wire_bytes) return error.PayloadTooLarge;
    var decoded = try message.decode(a, encoded_message); decoded.deinit(a);
    return makeRpc(a, &.{}, &.{encoded_message}, null);
}
pub fn decodePublishes(a: std.mem.Allocator, bytes: []const u8) (Error || std.mem.Allocator.Error)![][]u8 {
    if (bytes.len > max_rpc_bytes) return error.PayloadTooLarge; var rpc = try capnp.Reader.init(bytes); const root = try rpc.root(); const pubs = try rpc.getDataListAlloc(a, root, 1);
    if (pubs.len > lim.max_publishes_per_rpc) { capnp.Reader.freeDataList(a, pubs); return error.PayloadTooLarge; }
    for (pubs) |encoded| { if (encoded.len > lim.max_gossip_message_wire_bytes) { capnp.Reader.freeDataList(a, pubs); return error.PayloadTooLarge; } var decoded = message.decode(a, encoded) catch |err| { capnp.Reader.freeDataList(a, pubs); return err; }; decoded.deinit(a); }
    return pubs;
}
pub fn decodeFirstPublish(a: std.mem.Allocator, bytes: []const u8) (Error || std.mem.Allocator.Error)!?[]u8 { const all = try decodePublishes(a, bytes); if (all.len == 0) { a.free(all); return null; } const first = all[0]; for (all[1..]) |v| a.free(v); a.free(all); return first; }
pub fn freePublishBlobs(a: std.mem.Allocator, values: [][]u8) void { capnp.Reader.freeDataList(a, values); }

test "WT gossip subscribe and publish RPC round trips" {
    const a = std.testing.allocator; const sub_wire = try encodeSubscribe(a, "blocks", true); defer a.free(sub_wire); var sub = (try decodeFirstSubscribe(a, sub_wire)).?; defer deinitSubscribeView(a, &sub); try std.testing.expect(sub.subscribe); try std.testing.expectEqualStrings("blocks", sub.topic);
    const msg = try message.encode(a, .{ .topic = "blocks", .data = "payload" }); defer a.free(msg); const pub_wire = try encodePublish(a, msg); defer a.free(pub_wire); const decoded = (try decodeFirstPublish(a, pub_wire)).?; defer a.free(decoded); try std.testing.expectEqualSlices(u8, msg, decoded);
}
test "WT gossip control RPC round trip" { const a = std.testing.allocator; const control = try emptyControl(a); defer a.free(control); const wire = try encodeControlOnlyRpc(a, control); defer a.free(wire); const decoded = (try decodeControlPayload(a, wire)).?; defer a.free(decoded); try std.testing.expectEqualSlices(u8, control, decoded); }
