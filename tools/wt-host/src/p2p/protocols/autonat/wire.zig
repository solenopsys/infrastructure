//! WT-owned AutoNAT message codecs. Payloads are Cap'n Proto flat messages;
//! stream framing uses the WT unsigned-varint length prefix.

const std = @import("std");
const Io = std.Io;
const capnp = @import("../../primitives/capnp.zig");
const schema = @import("../../schema/generated.zig");
const varint = @import("../../primitives/varint.zig");

pub const v1_protocol_line: []const u8 = "/wt/p2p/autonat/1\n";
pub const v1_protocol_id: []const u8 = std.mem.trimEnd(u8, v1_protocol_line, "\n");
pub const v2_dial_request_line: []const u8 = "/wt/p2p/autonat/2/dial-request\n";
pub const v2_dial_request_id: []const u8 = std.mem.trimEnd(u8, v2_dial_request_line, "\n");
pub const v2_dial_back_line: []const u8 = "/wt/p2p/autonat/2/dial-back\n";
pub const v2_dial_back_id: []const u8 = std.mem.trimEnd(u8, v2_dial_back_line, "\n");

pub const Error = capnp.Error || error{
    MessageTooLarge,
    UnsupportedField,
    InvalidMessageType,
    MissingRequiredField,
    AmplificationDataTooLarge,
    InvalidStatus,
} || std.mem.Allocator.Error;

pub const Limits = struct {
    max_frame_bytes: usize = 64 * 1024,
    max_addrs: usize = 32,
    max_addr_bytes: usize = 1024,
    max_status_text_bytes: usize = 256,
    max_peer_id_bytes: usize = 128,
    max_dial_data_chunk_bytes: usize = 4096,
    pub const standard: Limits = .{};
};

pub const V1MessageType = enum(u32) { dial = 0, dial_response = 1 };
pub const V1ResponseStatus = enum(u32) { ok = 0, e_dial_error = 100, e_dial_refused = 101, e_bad_request = 200, e_internal_error = 300 };
pub const V1Dial = struct { peer_id: ?[]const u8 = null, addrs: []const []const u8 = &.{} };
pub const V1DialResponse = struct { status: V1ResponseStatus, status_text: ?[]const u8 = null, addr: ?[]const u8 = null };
pub const V1Message = union(enum) { dial: V1Dial, dial_response: V1DialResponse };

fn builder(allocator: std.mem.Allocator, data_words: u16, pointer_words: u16) Error!capnp.Builder {
    return capnp.Builder.init(allocator, data_words, pointer_words) catch |err| return err;
}

fn copyOptional(allocator: std.mem.Allocator, value: ?[]const u8) std.mem.Allocator.Error!?[]u8 {
    return if (value) |bytes| try allocator.dupe(u8, bytes) else null;
}

fn statusV1(value: u16) Error!V1ResponseStatus {
    return switch (value) { 0 => .ok, 100 => .e_dial_error, 101 => .e_dial_refused, 200 => .e_bad_request, 300 => .e_internal_error, else => error.InvalidStatus };
}

pub fn encodeV1(allocator: std.mem.Allocator, msg: V1Message) Error![]u8 {
    var out = try builder(allocator, schema.NatV1Frame.data_words, schema.NatV1Frame.pointer_words);
    defer out.deinit();
    const root = out.root();
    switch (msg) {
        .dial => |dial| {
            try validateAddrList(dial.addrs, Limits.standard);
            if (dial.peer_id) |id| if (id.len > Limits.standard.max_peer_id_bytes) return error.MessageTooLarge;
            out.setU16(root, 0, @intCast(@intFromEnum(V1MessageType.dial)));
            if (dial.peer_id) |id| try out.setData(root, 0, id);
            try out.setDataList(root, 1, dial.addrs);
        },
        .dial_response => |response| {
            out.setU16(root, 0, @intCast(@intFromEnum(V1MessageType.dial_response)));
            out.setU16(root, 2, @intCast(@intFromEnum(response.status)));
            if (response.status_text) |txt| {
                if (txt.len > Limits.standard.max_status_text_bytes) return error.MessageTooLarge;
                try out.setText(root, 2, txt);
            }
            if (response.addr) |addr| {
                if (addr.len > Limits.standard.max_addr_bytes) return error.MessageTooLarge;
                try out.setData(root, 3, addr);
            }
        },
    }
    const bytes = try out.finish();
    if (bytes.len > Limits.standard.max_frame_bytes) {
        allocator.free(bytes);
        return error.MessageTooLarge;
    }
    return bytes;
}

pub fn decodeV1Owned(allocator: std.mem.Allocator, bytes: []const u8, limits: Limits) Error!V1Message {
    if (bytes.len > limits.max_frame_bytes) return error.MessageTooLarge;
    var input = try capnp.Reader.init(bytes);
    const root = try input.root();
    return switch (try input.getU16(root, 0)) {
        0 => blk: {
            const peer_id = try copyOptional(allocator, try input.getData(root, 0));
            errdefer if (peer_id) |id| allocator.free(id);
            const addrs = try input.getDataListAlloc(allocator, root, 1);
            errdefer capnp.Reader.freeDataList(allocator, addrs);
            if (addrs.len > limits.max_addrs or (peer_id != null and peer_id.?.len > limits.max_peer_id_bytes)) return error.MessageTooLarge;
            for (addrs) |addr| if (addr.len > limits.max_addr_bytes) return error.MessageTooLarge;
            break :blk .{ .dial = .{ .peer_id = peer_id, .addrs = addrs } };
        },
        1 => blk: {
            const status = try statusV1(try input.getU16(root, 2));
            const text = try copyOptional(allocator, try input.getText(root, 2));
            errdefer if (text) |value| allocator.free(value);
            const addr = try copyOptional(allocator, try input.getData(root, 3));
            errdefer if (addr) |value| allocator.free(value);
            if (text != null and text.?.len > limits.max_status_text_bytes) return error.MessageTooLarge;
            if (addr != null and addr.?.len > limits.max_addr_bytes) return error.MessageTooLarge;
            break :blk .{ .dial_response = .{ .status = status, .status_text = text, .addr = addr } };
        },
        else => error.InvalidMessageType,
    };
}

pub const V2DialStatus = enum(u32) { unused = 0, e_dial_error = 100, e_dial_back_error = 101, ok = 200 };
pub const V2ResponseStatus = enum(u32) { e_internal_error = 0, e_request_rejected = 100, e_dial_refused = 101, ok = 200 };
pub const V2DialBackStatus = enum(u32) { ok = 0 };
pub const V2DialRequest = struct { addrs: []const []const u8 = &.{}, nonce: u64 };
pub const V2DialDataRequest = struct { addr_idx: u32, num_bytes: u64 };
pub const V2DialResponse = struct { status: V2ResponseStatus, addr_idx: u32 = 0, dial_status: V2DialStatus = .unused };
pub const V2DialDataResponse = struct { data: []const u8 };
pub const V2DialBack = struct { nonce: u64 };
pub const V2DialBackResponse = struct { status: V2DialBackStatus = .ok };
pub const V2RequestMessage = union(enum) { dial_request: V2DialRequest, dial_response: V2DialResponse, dial_data_request: V2DialDataRequest, dial_data_response: V2DialDataResponse };

const V2Frame = struct { kind: u16 = 0, status: u16 = 0, index: u32 = 0, dial_status: u16 = 0, num_bytes: u64 = 0, nonce: u64 = 0, addrs: []const []const u8 = &.{}, data: ?[]const u8 = null };

fn encodeV2(allocator: std.mem.Allocator, frame: V2Frame) Error![]u8 {
    try validateAddrList(frame.addrs, Limits.standard);
    if (frame.data) |data| if (data.len > Limits.standard.max_dial_data_chunk_bytes) return error.AmplificationDataTooLarge;
    var out = try builder(allocator, schema.NatV2Frame.data_words, schema.NatV2Frame.pointer_words);
    defer out.deinit();
    const root = out.root();
    out.setU16(root, 0, frame.kind);
    out.setU16(root, 2, frame.status);
    out.setU32(root, 4, frame.index);
    out.setU16(root, 8, frame.dial_status);
    out.setU64(root, 16, frame.num_bytes);
    out.setU64(root, 24, frame.nonce);
    try out.setDataList(root, 0, frame.addrs);
    if (frame.data) |data| try out.setData(root, 1, data);
    const bytes = try out.finish();
    if (bytes.len > Limits.standard.max_frame_bytes) {
        allocator.free(bytes);
        return error.MessageTooLarge;
    }
    return bytes;
}

pub fn encodeV2RequestMessage(allocator: std.mem.Allocator, msg: V2RequestMessage) Error![]u8 {
    return switch (msg) {
        .dial_request => |v| encodeV2(allocator, .{ .kind = 0, .nonce = v.nonce, .addrs = v.addrs }),
        .dial_response => |v| encodeV2(allocator, .{ .kind = 1, .status = @intCast(@intFromEnum(v.status)), .index = v.addr_idx, .dial_status = @intCast(@intFromEnum(v.dial_status)) }),
        .dial_data_request => |v| encodeV2(allocator, .{ .kind = 2, .index = v.addr_idx, .num_bytes = v.num_bytes }),
        .dial_data_response => |v| encodeV2(allocator, .{ .kind = 3, .data = v.data }),
    };
}

fn responseStatus(value: u16) Error!V2ResponseStatus {
    return switch (value) { 0 => .e_internal_error, 100 => .e_request_rejected, 101 => .e_dial_refused, 200 => .ok, else => error.InvalidStatus };
}
fn dialStatus(value: u16) Error!V2DialStatus {
    return switch (value) { 0 => .unused, 100 => .e_dial_error, 101 => .e_dial_back_error, 200 => .ok, else => error.InvalidStatus };
}

pub fn decodeV2RequestMessageOwned(allocator: std.mem.Allocator, bytes: []const u8, limits: Limits) Error!V2RequestMessage {
    if (bytes.len > limits.max_frame_bytes) return error.MessageTooLarge;
    var input = try capnp.Reader.init(bytes);
    const root = try input.root();
    const kind = try input.getU16(root, 0);
    const status = try input.getU16(root, 2);
    const index = try input.getU32(root, 4);
    const dial_status = try input.getU16(root, 8);
    const num_bytes = try input.getU64(root, 16);
    const nonce = try input.getU64(root, 24);
    return switch (kind) {
        0 => blk: {
            const addrs = try input.getDataListAlloc(allocator, root, 0);
            errdefer capnp.Reader.freeDataList(allocator, addrs);
            if (addrs.len > limits.max_addrs) return error.MessageTooLarge;
            for (addrs) |addr| if (addr.len > limits.max_addr_bytes) return error.MessageTooLarge;
            break :blk .{ .dial_request = .{ .addrs = addrs, .nonce = nonce } };
        },
        1 => .{ .dial_response = .{ .status = try responseStatus(status), .addr_idx = index, .dial_status = try dialStatus(dial_status) } },
        2 => .{ .dial_data_request = .{ .addr_idx = index, .num_bytes = num_bytes } },
        3 => blk: {
            const data = (try input.getData(root, 1)) orelse return error.MissingRequiredField;
            if (data.len > limits.max_dial_data_chunk_bytes) return error.AmplificationDataTooLarge;
            break :blk .{ .dial_data_response = .{ .data = try allocator.dupe(u8, data) } };
        },
        else => error.InvalidMessageType,
    };
}

pub fn encodeV2DialBack(allocator: std.mem.Allocator, msg: V2DialBack) Error![]u8 {
    var out = try builder(allocator, schema.NatDialBack.data_words, schema.NatDialBack.pointer_words);
    defer out.deinit();
    out.setU64(out.root(), 8, msg.nonce);
    return try out.finish();
}

pub fn encodeV2DialBackResponse(allocator: std.mem.Allocator, msg: V2DialBackResponse) Error![]u8 {
    var out = try builder(allocator, schema.NatDialBack.data_words, schema.NatDialBack.pointer_words);
    defer out.deinit();
    out.setU16(out.root(), 0, @intCast(@intFromEnum(msg.status)));
    return try out.finish();
}

pub fn decodeV2DialBack(bytes: []const u8) Error!V2DialBack {
    var input = try capnp.Reader.init(bytes);
    return .{ .nonce = try input.getU64(try input.root(), 8) };
}

pub fn decodeV2DialBackResponse(bytes: []const u8) Error!V2DialBackResponse {
    var input = try capnp.Reader.init(bytes);
    const status = try input.getU16(try input.root(), 0);
    if (status != 0) return error.InvalidStatus;
    return .{ .status = .ok };
}

fn validateAddrList(addrs: []const []const u8, limits: Limits) Error!void {
    if (addrs.len > limits.max_addrs) return error.MessageTooLarge;
    for (addrs) |addr| if (addr.len > limits.max_addr_bytes) return error.MessageTooLarge;
}

pub fn writeLengthPrefixed(w: *Io.Writer, payload: []const u8) Io.Writer.Error!void {
    var scratch: [varint.max_encoding_bytes]u8 = undefined;
    const prefix = varint.encodeToScratch(&scratch, payload.len);
    try Io.Writer.writeAll(w, prefix);
    try Io.Writer.writeAll(w, payload);
    try Io.Writer.flush(w);
}

pub fn readLengthPrefixedAlloc(r: *Io.Reader, allocator: std.mem.Allocator, max_total: usize) (Io.Reader.ShortError || Error)![]u8 {
    var encoded: [varint.max_encoding_bytes]u8 = undefined;
    var used: usize = 0;
    while (used < encoded.len) {
        const n = try r.readSliceShort(encoded[used..][0..1]);
        if (n == 0) return error.Truncated;
        used += n;
        const decoded = varint.decode(encoded[0..used]) catch continue;
        if (decoded.value > max_total or decoded.value > std.math.maxInt(usize)) return error.MessageTooLarge;
        const payload = try allocator.alloc(u8, @intCast(decoded.value));
        errdefer allocator.free(payload);
        var filled: usize = 0;
        while (filled < payload.len) {
            const nread = try r.readSliceShort(payload[filled..]);
            if (nread == 0) return error.Truncated;
            filled += nread;
        }
        return payload;
    }
    return error.Truncated;
}

pub fn freeV1Owned(allocator: std.mem.Allocator, msg: V1Message) void {
    switch (msg) {
        .dial => |dial| {
            if (dial.peer_id) |id| allocator.free(id);
            freeDataList(allocator, dial.addrs);
        },
        .dial_response => |response| {
            if (response.status_text) |text| allocator.free(text);
            if (response.addr) |addr| allocator.free(addr);
        },
    }
}

pub fn freeV2RequestMessageOwned(allocator: std.mem.Allocator, msg: V2RequestMessage) void {
    switch (msg) {
        .dial_request => |request| freeDataList(allocator, request.addrs),
        .dial_data_response => |response| if (response.data.len > 0) allocator.free(response.data),
        else => {},
    }
}

fn freeDataList(allocator: std.mem.Allocator, values: []const []const u8) void {
    for (values) |value| allocator.free(@constCast(value));
    allocator.free(@constCast(values));
}

test "WT AutoNAT v1 uses Cap'n Proto and round trips" {
    const a = std.testing.allocator;
    const addrs = [_][]const u8{"/ip4/203.0.113.8/udp/4001/quic-v1"};
    const wire = try encodeV1(a, .{ .dial = .{ .peer_id = "peer", .addrs = &addrs } });
    defer a.free(wire);
    const decoded = try decodeV1Owned(a, wire, .standard);
    defer freeV1Owned(a, decoded);
    try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, wire[0..4], .little));
    try std.testing.expectEqualStrings("peer", decoded.dial.peer_id.?);
    try std.testing.expectEqualStrings(addrs[0], decoded.dial.addrs[0]);
}

test "WT AutoNAT v2 dial request round trip" {
    const a = std.testing.allocator;
    const addrs = [_][]const u8{"/ip4/203.0.113.1/udp/4001/quic-v1"};
    const wire = try encodeV2RequestMessage(a, .{ .dial_request = .{ .addrs = &addrs, .nonce = 0xDEADBEEFCAFEBABE } });
    defer a.free(wire);
    const decoded = try decodeV2RequestMessageOwned(a, wire, .standard);
    defer freeV2RequestMessageOwned(a, decoded);
    try std.testing.expectEqual(@as(u64, 0xDEADBEEFCAFEBABE), decoded.dial_request.nonce);
    try std.testing.expectEqualStrings(addrs[0], decoded.dial_request.addrs[0]);
}
