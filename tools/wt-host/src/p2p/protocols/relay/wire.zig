//! WT relay request and reservation codecs. Payloads use the WT Cap'n Proto schema.

const std = @import("std");
const Io = std.Io;
const capnp = @import("../../primitives/capnp.zig");
const schema = @import("../../schema/generated.zig");
const varint = @import("../../primitives/varint.zig");

pub const hop_protocol_line: []const u8 = "/wt/p2p/relay/hop/1\n";
pub const hop_protocol_id: []const u8 = std.mem.trimEnd(u8, hop_protocol_line, "\n");
pub const stop_protocol_line: []const u8 = "/wt/p2p/relay/stop/1\n";
pub const stop_protocol_id: []const u8 = std.mem.trimEnd(u8, stop_protocol_line, "\n");

pub const Error = capnp.Error || error{ MessageTooLarge, InvalidMessageType, MissingRequiredField, TooManyAddrs, InvalidStatus } || std.mem.Allocator.Error;

pub const Limits = struct { max_frame_bytes: usize = 64 * 1024, max_peer_id_bytes: usize = 128, max_addrs: usize = 32, max_addr_bytes: usize = 1024, max_voucher_bytes: usize = 4096, pub const standard: Limits = .{}; };
pub const Status = enum(u32) { unused = 0, ok = 100, reservation_refused = 200, resource_limit_exceeded = 201, permission_denied = 202, connection_failed = 203, no_reservation = 204, malformed_message = 400, unexpected_message = 401 };
pub const HopType = enum(u32) { reserve = 0, connect = 1, status = 2 };
pub const StopType = enum(u32) { connect = 0, status = 1 };
pub const LimitView = struct { duration_sec: ?u32 = null, data_bytes: ?u64 = null };
pub const PeerView = struct { id: ?[]const u8 = null, addrs: []const []const u8 = &.{} };
pub const ReservationView = struct { expire_unix: u64 = 0, addrs: []const []const u8 = &.{}, voucher: ?[]const u8 = null };
pub const HopMessageView = struct { msg_type: HopType, peer: ?PeerView = null, reservation: ?ReservationView = null, limit: ?LimitView = null, status: ?Status = null };
pub const StopMessageView = struct { msg_type: StopType, peer: ?PeerView = null, limit: ?LimitView = null, status: ?Status = null };

pub const PeerOwned = struct { id: ?[]u8 = null, addrs: [][]u8 = &[_][]u8{}, pub fn deinit(self: *PeerOwned, allocator: std.mem.Allocator) void { if (self.id) |id| allocator.free(id); freeDataList(allocator, self.addrs); self.* = .{}; } };
pub const ReservationOwned = struct { expire_unix: u64 = 0, addrs: [][]u8 = &[_][]u8{}, voucher: ?[]u8 = null, pub fn deinit(self: *ReservationOwned, allocator: std.mem.Allocator) void { freeDataList(allocator, self.addrs); if (self.voucher) |v| allocator.free(v); self.* = .{}; } };
pub const LimitOwned = struct { duration_sec: ?u32 = null, data_bytes: ?u64 = null };
pub const HopMessageOwned = struct { msg_type: HopType, peer: ?PeerOwned = null, reservation: ?ReservationOwned = null, limit: ?LimitOwned = null, status: ?Status = null, pub fn deinit(self: *HopMessageOwned, allocator: std.mem.Allocator) void { if (self.peer) |*peer| peer.deinit(allocator); if (self.reservation) |*reservation| reservation.deinit(allocator); self.* = .{ .msg_type = .status }; } };
pub const StopMessageOwned = struct { msg_type: StopType, peer: ?PeerOwned = null, limit: ?LimitOwned = null, status: ?Status = null, pub fn deinit(self: *StopMessageOwned, allocator: std.mem.Allocator) void { if (self.peer) |*peer| peer.deinit(allocator); self.* = .{ .msg_type = .status }; } };

fn statusFromU16(value: u16) Error!Status { return switch (value) { 0 => .unused, 100 => .ok, 200 => .reservation_refused, 201 => .resource_limit_exceeded, 202 => .permission_denied, 203 => .connection_failed, 204 => .no_reservation, 400 => .malformed_message, 401 => .unexpected_message, else => error.InvalidStatus }; }
fn hopFromU16(value: u16) Error!HopType { return switch (value) { 0 => .reserve, 1 => .connect, 2 => .status, else => error.InvalidMessageType }; }
fn stopFromU16(value: u16) Error!StopType { return switch (value) { 0 => .connect, 1 => .status, else => error.InvalidMessageType }; }
fn freeDataList(allocator: std.mem.Allocator, values: [][]u8) void { capnp.Reader.freeDataList(allocator, values); }
fn freeConstDataList(allocator: std.mem.Allocator, values: []const []const u8) void { for (values) |value| allocator.free(@constCast(value)); allocator.free(@constCast(values)); }
fn validateAddrs(addrs: [][]u8, limits: Limits) Error!void { if (addrs.len > limits.max_addrs) return error.TooManyAddrs; for (addrs) |addr| if (addr.len > limits.max_addr_bytes) return error.MessageTooLarge; }
fn setPeer(out: *capnp.Builder, root: capnp.Struct, peer: PeerView, present_bit: usize) !void { out.setBool(root, present_bit, true); if (peer.id) |id| try out.setData(root, 0, id); try out.setDataList(root, 1, peer.addrs); }
fn decodePeer(input: *capnp.Reader, allocator: std.mem.Allocator, root: capnp.Struct, limits: Limits) Error!PeerOwned { const id = try input.getData(root, 0); if (id != null and id.?.len > limits.max_peer_id_bytes) return error.MessageTooLarge; const addrs = try input.getDataListAlloc(allocator, root, 1); errdefer freeDataList(allocator, addrs); try validateAddrs(addrs, limits); return .{ .id = if (id) |value| try allocator.dupe(u8, value) else null, .addrs = addrs }; }

pub fn encodeHop(allocator: std.mem.Allocator, msg: HopMessageView) ![]u8 {
    var out = try capnp.Builder.init(allocator, schema.RelayHopFrame.data_words, schema.RelayHopFrame.pointer_words); defer out.deinit(); const root = out.root();
    out.setU16(root, 0, @intCast(@intFromEnum(msg.msg_type)));
    if (msg.status) |status| { out.setBool(root, 195, true); out.setU16(root, 2, @intCast(@intFromEnum(status))); }
    if (msg.peer) |peer| try setPeer(&out, root, peer, 192);
    if (msg.reservation) |reservation| { out.setBool(root, 193, true); out.setU64(root, 8, reservation.expire_unix); try out.setDataList(root, 2, reservation.addrs); if (reservation.voucher) |voucher| try out.setData(root, 3, voucher); }
    if (msg.limit) |limit| { out.setBool(root, 194, true); if (limit.duration_sec) |duration| { out.setBool(root, 196, true); out.setU32(root, 4, duration); } if (limit.data_bytes) |bytes| { out.setBool(root, 197, true); out.setU64(root, 16, bytes); } }
    return try out.finish();
}
pub fn encodeStop(allocator: std.mem.Allocator, msg: StopMessageView) ![]u8 {
    var out = try capnp.Builder.init(allocator, schema.RelayStopFrame.data_words, schema.RelayStopFrame.pointer_words); defer out.deinit(); const root = out.root();
    out.setU16(root, 0, @intCast(@intFromEnum(msg.msg_type)));
    if (msg.status) |status| { out.setBool(root, 130, true); out.setU16(root, 2, @intCast(@intFromEnum(status))); }
    if (msg.peer) |peer| try setPeer(&out, root, peer, 128);
    if (msg.limit) |limit| { out.setBool(root, 129, true); if (limit.duration_sec) |duration| { out.setBool(root, 131, true); out.setU32(root, 4, duration); } if (limit.data_bytes) |bytes| { out.setBool(root, 132, true); out.setU64(root, 8, bytes); } }
    return try out.finish();
}
pub fn decodeHopOwned(allocator: std.mem.Allocator, bytes: []const u8, limits: Limits) Error!HopMessageOwned {
    if (bytes.len > limits.max_frame_bytes) return error.MessageTooLarge; var input = try capnp.Reader.init(bytes); const root = try input.root();
    var out = HopMessageOwned{ .msg_type = try hopFromU16(try input.getU16(root, 0)) }; errdefer out.deinit(allocator);
    if (try input.getBool(root, 192)) out.peer = try decodePeer(&input, allocator, root, limits);
    if (try input.getBool(root, 193)) { const addrs = try input.getDataListAlloc(allocator, root, 2); errdefer freeDataList(allocator, addrs); try validateAddrs(addrs, limits); const voucher = try input.getData(root, 3); if (voucher != null and voucher.?.len > limits.max_voucher_bytes) return error.MessageTooLarge; out.reservation = .{ .expire_unix = try input.getU64(root, 8), .addrs = addrs, .voucher = if (voucher) |v| try allocator.dupe(u8, v) else null }; }
    if (try input.getBool(root, 194)) out.limit = .{ .duration_sec = if (try input.getBool(root, 196)) try input.getU32(root, 4) else null, .data_bytes = if (try input.getBool(root, 197)) try input.getU64(root, 16) else null };
    if (try input.getBool(root, 195)) out.status = try statusFromU16(try input.getU16(root, 2)); return out;
}
pub fn decodeStopOwned(allocator: std.mem.Allocator, bytes: []const u8, limits: Limits) Error!StopMessageOwned {
    if (bytes.len > limits.max_frame_bytes) return error.MessageTooLarge; var input = try capnp.Reader.init(bytes); const root = try input.root();
    var out = StopMessageOwned{ .msg_type = try stopFromU16(try input.getU16(root, 0)) }; errdefer out.deinit(allocator);
    if (try input.getBool(root, 128)) out.peer = try decodePeer(&input, allocator, root, limits);
    if (try input.getBool(root, 129)) out.limit = .{ .duration_sec = if (try input.getBool(root, 131)) try input.getU32(root, 4) else null, .data_bytes = if (try input.getBool(root, 132)) try input.getU64(root, 8) else null };
    if (try input.getBool(root, 130)) out.status = try statusFromU16(try input.getU16(root, 2)); return out;
}

pub fn writeLengthPrefixed(w: *Io.Writer, payload: []const u8) Io.Writer.Error!void { var scratch: [varint.max_encoding_bytes]u8 = undefined; const prefix = varint.encodeToScratch(&scratch, payload.len); try Io.Writer.writeAll(w, prefix); try Io.Writer.writeAll(w, payload); try Io.Writer.flush(w); }
pub fn readLengthPrefixedAlloc(r: *Io.Reader, allocator: std.mem.Allocator, max_total: usize) (Io.Reader.ShortError || Error)![]u8 { var encoded: [varint.max_encoding_bytes]u8 = undefined; var used: usize = 0; while (used < encoded.len) { const n = try r.readSliceShort(encoded[used..][0..1]); if (n == 0) return error.Truncated; used += n; const d = varint.decode(encoded[0..used]) catch continue; if (d.value > max_total or d.value > std.math.maxInt(usize)) return error.MessageTooLarge; const bytes = try allocator.alloc(u8, @intCast(d.value)); errdefer allocator.free(bytes); var pos: usize = 0; while (pos < bytes.len) { const got = try r.readSliceShort(bytes[pos..]); if (got == 0) return error.Truncated; pos += got; } return bytes; } return error.Truncated; }

pub const voucher_domain: []const u8 = "wt-relay-reservation-v1";
pub const voucher_payload_type: []const u8 = "wt.relay-reservation.v1";
pub fn buildReservationVoucherPayload(allocator: std.mem.Allocator, relay_id_wire: []const u8, peer_id_wire: []const u8, expiration_ns: u64) ![]u8 { var out = try capnp.Builder.init(allocator, schema.RelayReservationVoucher.data_words, schema.RelayReservationVoucher.pointer_words); defer out.deinit(); const root = out.root(); try out.setData(root, 0, relay_id_wire); try out.setData(root, 1, peer_id_wire); out.setU64(root, 0, expiration_ns); return try out.finish(); }
pub fn buildSignedEnvelopeSigningInput(allocator: std.mem.Allocator, domain: []const u8, payload_type: []const u8, payload: []const u8) ![]u8 { var out = std.ArrayList(u8).empty; errdefer out.deinit(allocator); for ([_][]const u8{ domain, payload_type, payload }) |value| { var scratch: [varint.max_encoding_bytes]u8 = undefined; const prefix = varint.encodeToScratch(&scratch, value.len); try out.appendSlice(allocator, prefix); try out.appendSlice(allocator, value); } return try out.toOwnedSlice(allocator); }
pub fn buildSignedEnvelope(allocator: std.mem.Allocator, public_key: []const u8, payload_type: []const u8, payload: []const u8, signature: []const u8) ![]u8 { var out = try capnp.Builder.init(allocator, schema.SignedEnvelope.data_words, schema.SignedEnvelope.pointer_words); defer out.deinit(); const root = out.root(); try out.setData(root, 0, public_key); try out.setData(root, 1, payload_type); try out.setData(root, 2, payload); try out.setData(root, 3, signature); return try out.finish(); }

test "WT relay signed voucher and hop/stop Capnp round trips" {
    const a = std.testing.allocator; const signing = try buildSignedEnvelopeSigningInput(a, "d", "t", "PL"); defer a.free(signing); try std.testing.expectEqualSlices(u8, &.{ 1, 'd', 1, 't', 2, 'P', 'L' }, signing);
    const payload = try buildReservationVoucherPayload(a, "relay", "peer", 12345); defer a.free(payload); var input = try capnp.Reader.init(payload); const root = try input.root(); try std.testing.expectEqualStrings("relay", (try input.getData(root, 0)).?); try std.testing.expectEqualStrings("peer", (try input.getData(root, 1)).?); try std.testing.expectEqual(@as(u64, 12345), try input.getU64(root, 0));
    const addrs = [_][]const u8{"/ip4/1.2.3.4/udp/4001/quic-v1"}; const hop = try encodeHop(a, .{ .msg_type = .status, .peer = .{ .id = "peer", .addrs = &addrs }, .reservation = .{ .expire_unix = 42, .addrs = &addrs, .voucher = "v" }, .limit = .{ .duration_sec = 60, .data_bytes = 1024 }, .status = .ok }); defer a.free(hop);
    var decoded = try decodeHopOwned(a, hop, .standard); defer decoded.deinit(a); try std.testing.expectEqual(HopType.status, decoded.msg_type); try std.testing.expectEqual(Status.ok, decoded.status.?); try std.testing.expectEqualStrings("peer", decoded.peer.?.id.?); try std.testing.expectEqual(@as(u64, 42), decoded.reservation.?.expire_unix); try std.testing.expectEqual(@as(u32, 60), decoded.limit.?.duration_sec.?);
    const stop = try encodeStop(a, .{ .msg_type = .connect, .peer = .{ .id = "peer", .addrs = &addrs }, .limit = .{ .data_bytes = 7 }, .status = .permission_denied }); defer a.free(stop); var stop_decoded = try decodeStopOwned(a, stop, .standard); defer stop_decoded.deinit(a); try std.testing.expectEqual(Status.permission_denied, stop_decoded.status.?); try std.testing.expectEqual(@as(u64, 7), stop_decoded.limit.?.data_bytes.?);
}
