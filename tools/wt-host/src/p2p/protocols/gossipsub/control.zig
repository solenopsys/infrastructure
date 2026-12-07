//! WT gossip control messages encoded with the typed Cap'n Proto schema.
const std = @import("std");
const capnp = @import("../../primitives/capnp.zig");
const schema = @import("../../schema/generated.zig");
const errors = @import("../../primitives/errors.zig");
const lim = @import("wire_limits.zig");

pub const Error = errors.GossipsubError || capnp.Error || error{ MissingPruneTopic, MissingIHaveTopic, PayloadTooLarge };
fn checkTopic(value: []const u8) Error!void { if (value.len > lim.max_topic_str_bytes) return error.PayloadTooLarge; }
fn checkIds(ids: []const []const u8) Error!void { if (ids.len > lim.max_message_ids_per_entry) return error.PayloadTooLarge; for (ids) |id| if (id.len > lim.max_message_id_bytes) return error.PayloadTooLarge; }

fn wrapControl(a: std.mem.Allocator, field: u16, item: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    var out = try capnp.Builder.init(a, schema.GossipControl.data_words, schema.GossipControl.pointer_words); defer out.deinit(); const root = out.root(); const entries = [_][]const u8{item}; try out.setDataList(root, field, &entries); return out.finish();
}
fn firstControlItem(a: std.mem.Allocator, wire: []const u8, field: u16) (Error || std.mem.Allocator.Error)!?[]u8 {
    if (wire.len > lim.max_control_entry_bytes) return error.PayloadTooLarge;
    var input = try capnp.Reader.init(wire); const root = try input.root(); const items = try input.getDataListAlloc(a, root, field); defer capnp.Reader.freeDataList(a, items);
    if (items.len == 0) return null; if (items[0].len > lim.max_control_entry_bytes) return error.PayloadTooLarge; return try a.dupe(u8, items[0]);
}
fn encodeIHaveItem(a: std.mem.Allocator, topic: []const u8, ids: []const []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    try checkTopic(topic); try checkIds(ids); var out = try capnp.Builder.init(a, schema.GossipIHave.data_words, schema.GossipIHave.pointer_words); defer out.deinit(); const root = out.root(); try out.setText(root, 0, topic); try out.setDataList(root, 1, ids); return out.finish();
}
pub fn encodeIHave(a: std.mem.Allocator, topic: []const u8, ids: []const []const u8) (Error || std.mem.Allocator.Error)![]u8 { const item = try encodeIHaveItem(a, topic, ids); defer a.free(item); return wrapControl(a, 0, item); }
pub const IHaveOwned = struct { topic: []u8, message_ids: [][]u8, pub fn deinit(self: *IHaveOwned, a: std.mem.Allocator) void { a.free(self.topic); capnp.Reader.freeDataList(a, self.message_ids); self.* = undefined; } };
pub fn deinitIHaveOwned(a: std.mem.Allocator, v: *IHaveOwned) void { v.deinit(a); }
pub fn decodeFirstIHave(a: std.mem.Allocator, control: []const u8) (Error || std.mem.Allocator.Error)!?IHaveOwned {
    const item = (try firstControlItem(a, control, 0)) orelse return null; defer a.free(item); var input = try capnp.Reader.init(item); const root = try input.root(); const topic = (try input.getText(root, 0)) orelse return error.MissingIHaveTopic; try checkTopic(topic); const ids = try input.getDataListAlloc(a, root, 1); errdefer capnp.Reader.freeDataList(a, ids); try checkIdsConst(ids); return .{ .topic = try a.dupe(u8, topic), .message_ids = ids };
}
fn checkIdsConst(ids: []const []u8) Error!void { if (ids.len > lim.max_message_ids_per_entry) return error.PayloadTooLarge; for (ids) |id| if (id.len > lim.max_message_id_bytes) return error.PayloadTooLarge; }

fn encodeIdsItem(a: std.mem.Allocator, ids: []const []const u8) (Error || std.mem.Allocator.Error)![]u8 { try checkIds(ids); var out = try capnp.Builder.init(a, schema.GossipIWant.data_words, schema.GossipIWant.pointer_words); defer out.deinit(); try out.setDataList(out.root(), 0, ids); return out.finish(); }
pub const IWantOwned = struct { message_ids: [][]u8, pub fn deinit(self: *IWantOwned, a: std.mem.Allocator) void { capnp.Reader.freeDataList(a, self.message_ids); self.* = undefined; } };
pub fn encodeIWant(a: std.mem.Allocator, ids: []const []const u8) (Error || std.mem.Allocator.Error)![]u8 { const item = try encodeIdsItem(a, ids); defer a.free(item); return wrapControl(a, 1, item); }
pub fn decodeFirstIWant(a: std.mem.Allocator, control: []const u8) (Error || std.mem.Allocator.Error)!?IWantOwned { const item = (try firstControlItem(a, control, 1)) orelse return null; defer a.free(item); var input = try capnp.Reader.init(item); const ids = try input.getDataListAlloc(a, try input.root(), 0); errdefer capnp.Reader.freeDataList(a, ids); try checkIdsConst(ids); return .{ .message_ids = ids }; }
pub const IDontWantOwned = IWantOwned;
pub fn deinitIWantOwned(a: std.mem.Allocator, v: *IWantOwned) void { v.deinit(a); }
pub fn deinitIDontWantOwned(a: std.mem.Allocator, v: *IDontWantOwned) void { v.deinit(a); }
pub fn encodeIDontWant(a: std.mem.Allocator, ids: []const []const u8) (Error || std.mem.Allocator.Error)![]u8 { const item = try encodeIdsItem(a, ids); defer a.free(item); return wrapControl(a, 4, item); }
pub fn decodeFirstIDontWant(a: std.mem.Allocator, control: []const u8) (Error || std.mem.Allocator.Error)!?IDontWantOwned { const item = (try firstControlItem(a, control, 4)) orelse return null; defer a.free(item); var input = try capnp.Reader.init(item); const ids = try input.getDataListAlloc(a, try input.root(), 0); errdefer capnp.Reader.freeDataList(a, ids); try checkIdsConst(ids); return .{ .message_ids = ids }; }

pub fn encodeGraft(a: std.mem.Allocator, topic: []const u8) (Error || std.mem.Allocator.Error)![]u8 { try checkTopic(topic); var item = try capnp.Builder.init(a, schema.GossipIWant.data_words, schema.GossipIWant.pointer_words); defer item.deinit(); try item.setText(item.root(), 0, topic); const encoded = try item.finish(); defer a.free(encoded); return wrapControl(a, 2, encoded); }
pub fn decodeFirstGraftTopic(a: std.mem.Allocator, control: []const u8) (Error || std.mem.Allocator.Error)!?[]u8 { const item = (try firstControlItem(a, control, 2)) orelse return null; defer a.free(item); var input = try capnp.Reader.init(item); const topic = (try input.getText(try input.root(), 0)) orelse return error.MissingPruneTopic; try checkTopic(topic); return try a.dupe(u8, topic); }

pub fn encodePrune(a: std.mem.Allocator, topic: []const u8, backoff: ?u64) (Error || std.mem.Allocator.Error)![]u8 { return encodePruneWithPeers(a, topic, backoff, &.{}); }
pub const PruneView = struct { topic: []u8, backoff_seconds: ?u64 };
pub fn decodeFirstPrune(a: std.mem.Allocator, control: []const u8) (Error || std.mem.Allocator.Error)!?PruneView { const item = (try firstControlItem(a, control, 3)) orelse return null; defer a.free(item); var input = try capnp.Reader.init(item); const root = try input.root(); const topic = (try input.getText(root, 0)) orelse return error.MissingPruneTopic; try checkTopic(topic); return .{ .topic = try a.dupe(u8, topic), .backoff_seconds = if (try input.getBool(root, 64)) try input.getU64(root, 0) else null }; }
pub fn deinitPruneView(a: std.mem.Allocator, p: *PruneView) void { a.free(p.topic); p.* = undefined; }

pub const PeerInfoOwned = struct { peer_id: ?[]u8 = null, signed_peer_record: ?[]u8 = null };
pub const PruneWithPeersOwned = struct { topic: []u8, backoff_seconds: ?u64 = null, peers: []PeerInfoOwned };
pub fn deinitPeerInfoOwned(a: std.mem.Allocator, p: *PeerInfoOwned) void { if (p.peer_id) |x| a.free(x); if (p.signed_peer_record) |x| a.free(x); p.* = .{}; }
pub fn deinitPruneWithPeersOwned(a: std.mem.Allocator, p: *PruneWithPeersOwned) void { a.free(p.topic); for (p.peers) |*peer| deinitPeerInfoOwned(a, peer); a.free(p.peers); p.* = undefined; }
fn encodePeerItem(a: std.mem.Allocator, p: PeerInfoOwned) (Error || std.mem.Allocator.Error)![]u8 { var out = try capnp.Builder.init(a, schema.GossipIHave.data_words, schema.GossipIHave.pointer_words); defer out.deinit(); const root = out.root(); if (p.peer_id) |id| { if (id.len > lim.max_message_id_bytes) return error.PayloadTooLarge; try out.setData(root, 0, id); } if (p.signed_peer_record) |record| { if (record.len > lim.max_control_entry_bytes) return error.PayloadTooLarge; try out.setData(root, 1, record); } return out.finish(); }
pub fn encodePruneWithPeers(a: std.mem.Allocator, topic: []const u8, backoff: ?u64, peers: []const PeerInfoOwned) (Error || std.mem.Allocator.Error)![]u8 {
    try checkTopic(topic); if (peers.len > lim.max_message_ids_per_entry) return error.PayloadTooLarge; var encoded_peers = try a.alloc([]const u8, peers.len); defer a.free(encoded_peers); var count: usize = 0; defer for (encoded_peers[0..count]) |v| a.free(v);
    for (peers, 0..) |peer, i| { encoded_peers[i] = try encodePeerItem(a, peer); count += 1; }
    var item = try capnp.Builder.init(a, schema.GossipPrune.data_words, schema.GossipPrune.pointer_words); defer item.deinit(); const root = item.root(); try item.setText(root, 0, topic); if (backoff) |value| { item.setBool(root, 64, true); item.setU64(root, 0, value); } try item.setDataList(root, 1, encoded_peers); const bytes = try item.finish(); defer a.free(bytes); return wrapControl(a, 3, bytes);
}
fn decodePeerItem(a: std.mem.Allocator, wire: []const u8) (Error || std.mem.Allocator.Error)!PeerInfoOwned { var input = try capnp.Reader.init(wire); const root = try input.root(); const id = try input.getData(root, 0); const record = try input.getData(root, 1); if (id != null and id.?.len > lim.max_message_id_bytes) return error.PayloadTooLarge; if (record != null and record.?.len > lim.max_control_entry_bytes) return error.PayloadTooLarge; return .{ .peer_id = if (id) |v| try a.dupe(u8, v) else null, .signed_peer_record = if (record) |v| try a.dupe(u8, v) else null }; }
pub fn decodeFirstPruneWithPeers(a: std.mem.Allocator, control: []const u8) (Error || std.mem.Allocator.Error)!?PruneWithPeersOwned {
    const item = (try firstControlItem(a, control, 3)) orelse return null; defer a.free(item); var input = try capnp.Reader.init(item); const root = try input.root(); const topic = (try input.getText(root, 0)) orelse return error.MissingPruneTopic; try checkTopic(topic); const encoded_peers = try input.getDataListAlloc(a, root, 1); defer capnp.Reader.freeDataList(a, encoded_peers); if (encoded_peers.len > lim.max_message_ids_per_entry) return error.PayloadTooLarge; const peers = try a.alloc(PeerInfoOwned, encoded_peers.len); errdefer a.free(peers); var count: usize = 0; errdefer for (peers[0..count]) |*p| deinitPeerInfoOwned(a, p);
    for (encoded_peers, 0..) |bytes, i| { peers[i] = try decodePeerItem(a, bytes); count += 1; }
    return .{ .topic = try a.dupe(u8, topic), .backoff_seconds = if (try input.getBool(root, 64)) try input.getU64(root, 0) else null, .peers = peers };
}

pub const ControlExtensionsView = struct { partial_messages: ?bool = null };
pub fn encodeControlExtensions(a: std.mem.Allocator, view: ControlExtensionsView) (Error || std.mem.Allocator.Error)![]u8 { var out = try capnp.Builder.init(a, schema.GossipControl.data_words, schema.GossipControl.pointer_words); defer out.deinit(); const root = out.root(); if (view.partial_messages) |value| { out.setBool(root, 0, value); out.setBool(root, 1, true); } return out.finish(); }
pub fn encodeControlMessageExtensionsOnly(a: std.mem.Allocator, view: ControlExtensionsView) (Error || std.mem.Allocator.Error)![]u8 { const payload = try encodeControlExtensions(a, view); defer a.free(payload); var out = try capnp.Builder.init(a, schema.GossipControl.data_words, schema.GossipControl.pointer_words); defer out.deinit(); try out.setData(out.root(), 5, payload); return out.finish(); }
pub fn decodeFirstControlExtensions(control: []const u8) Error!?ControlExtensionsView { var outer = try capnp.Reader.init(control); const root = try outer.root(); const bytes = try outer.getData(root, 5) orelse return null; var inner = try capnp.Reader.init(bytes); const ext = try inner.root(); if (!(try inner.getBool(ext, 1))) return .{}; return .{ .partial_messages = try inner.getBool(ext, 0) }; }

test "WT Capnp IHAVE, IWANT, graft, prune and PX round trips" {
    const a = std.testing.allocator; const ids = [_][]const u8{"m1", "m2"}; const ih = try encodeIHave(a, "topic", &ids); defer a.free(ih); var got = (try decodeFirstIHave(a, ih)).?; defer got.deinit(a); try std.testing.expectEqualStrings("topic", got.topic); try std.testing.expectEqual(@as(usize, 2), got.message_ids.len);
    const iw = try encodeIWant(a, &ids); defer a.free(iw); var want = (try decodeFirstIWant(a, iw)).?; defer want.deinit(a); try std.testing.expectEqual(@as(usize, 2), want.message_ids.len);
    const graft = try encodeGraft(a, "topic"); defer a.free(graft); const graft_topic = (try decodeFirstGraftTopic(a, graft)).?; defer a.free(graft_topic); try std.testing.expectEqualStrings("topic", graft_topic);
    var peers = [_]PeerInfoOwned{.{ .peer_id = @constCast("peer"), .signed_peer_record = @constCast("record") }}; const prune = try encodePruneWithPeers(a, "topic", 12, &peers); defer a.free(prune); var decoded = (try decodeFirstPruneWithPeers(a, prune)).?; defer deinitPruneWithPeersOwned(a, &decoded); try std.testing.expectEqual(@as(u64, 12), decoded.backoff_seconds.?); try std.testing.expectEqualStrings("record", decoded.peers[0].signed_peer_record.?);
}
test "WT Capnp control extension round trip" { const a = std.testing.allocator; const wire = try encodeControlMessageExtensionsOnly(a, .{ .partial_messages = true }); defer a.free(wire); const decoded = (try decodeFirstControlExtensions(wire)).?; try std.testing.expect(decoded.partial_messages.?); }
