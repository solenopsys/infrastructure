//! WT direct-connection upgrade handshake over the relay path.

const std = @import("std");
const Io = std.Io;
const capnp = @import("../../primitives/capnp.zig");
const schema = @import("../../schema/generated.zig");
const varint = @import("../../primitives/varint.zig");

pub const protocol_line: []const u8 = "/wt/p2p/dcutr/1\n";
pub const protocol_id: []const u8 = std.mem.trimEnd(u8, protocol_line, "\n");

pub const Error = capnp.Error || error{
    MessageTooLarge,
    InvalidMessageType,
    TooManyAddrs,
    MissingRequiredField,
} || std.mem.Allocator.Error;

pub const Limits = struct {
    max_frame_bytes: usize = 4096,
    max_addrs: usize = 32,
    max_addr_bytes: usize = 1024,

    pub const standard: Limits = .{};
};

pub const PunchType = enum(u32) {
    connect = 100,
    sync = 300,
};

pub const MessageView = struct {
    msg_type: PunchType,
    obs_addrs: []const []const u8 = &.{},
};

pub const MessageOwned = struct {
    msg_type: PunchType,
    obs_addrs: [][]u8 = &[_][]u8{},

    pub fn deinit(self: *MessageOwned, allocator: std.mem.Allocator) void {
        for (self.obs_addrs) |a| allocator.free(a);
        if (self.obs_addrs.len > 0) allocator.free(self.obs_addrs);
        self.* = .{ .msg_type = .sync };
    }
};

fn decodePunchType(v: u64) Error!PunchType {
    return switch (v) {
        100 => .connect,
        300 => .sync,
        else => error.InvalidMessageType,
    };
}

pub fn encode(allocator: std.mem.Allocator, msg: MessageView) ![]u8 {
    var message = try capnp.Builder.init(allocator, schema.Dcutr.data_words, schema.Dcutr.pointer_words);
    defer message.deinit();
    const root = message.root();
    message.setU16(root, 0, @intCast(@intFromEnum(msg.msg_type)));
    try message.setDataList(root, 0, msg.obs_addrs);
    return try message.finish();
}

pub fn decodeOwned(allocator: std.mem.Allocator, wire_bytes: []const u8, limits: Limits) Error!MessageOwned {
    if (wire_bytes.len > limits.max_frame_bytes) return error.MessageTooLarge;
    var message = try capnp.Reader.init(wire_bytes);
    const root = try message.root();
    const kind = try decodePunchType(try message.getU16(root, 0));
    const addrs = try message.getDataListAlloc(allocator, root, 0);
    errdefer capnp.Reader.freeDataList(allocator, addrs);
    if (addrs.len > limits.max_addrs) return error.TooManyAddrs;
    for (addrs) |addr| if (addr.len > limits.max_addr_bytes) return error.MessageTooLarge;
    return .{ .msg_type = kind, .obs_addrs = addrs };
}

pub fn writeLengthPrefixed(w: *Io.Writer, payload: []const u8) Io.Writer.Error!void {
    var scratch: [varint.max_encoding_bytes]u8 = undefined;
    const prefix = varint.encodeToScratch(&scratch, payload.len);
    try Io.Writer.writeAll(w, prefix);
    try Io.Writer.writeAll(w, payload);
    try Io.Writer.flush(w);
}

pub fn readLengthPrefixedAlloc(r: *Io.Reader, allocator: std.mem.Allocator, max_total: usize) (Io.Reader.ShortError || Error)![]u8 {
    var len_buf: [varint.max_encoding_bytes]u8 = undefined;
    var got: usize = 0;
    while (got < len_buf.len) {
        const n = try r.readSliceShort(len_buf[got..][0..1]);
        if (n == 0) return error.Truncated;
        got += n;
        const d = varint.decode(len_buf[0..got]) catch continue;
        if (d.value > max_total) return error.MessageTooLarge;
        if (d.value > std.math.maxInt(usize)) return error.MessageTooLarge;
        const payload = try allocator.alloc(u8, @intCast(d.value));
        errdefer allocator.free(payload);
        var filled: usize = 0;
        while (filled < payload.len) {
            const m = try r.readSliceShort(payload[filled..]);
            if (m == 0) return error.Truncated;
            filled += m;
        }
        return payload;
    }
    return error.Truncated;
}

test "connect round trip" {
    const a = std.testing.allocator;
    const wire_bytes = try encode(a, .{
        .msg_type = .connect,
        .obs_addrs = &.{"/ip4/1.2.3.4/udp/4001/quic-v1"},
    });
    defer a.free(wire_bytes);
    var decoded = try decodeOwned(a, wire_bytes, .standard);
    defer decoded.deinit(a);
    try std.testing.expectEqual(PunchType.connect, decoded.msg_type);
    try std.testing.expectEqual(@as(usize, 1), decoded.obs_addrs.len);
}
