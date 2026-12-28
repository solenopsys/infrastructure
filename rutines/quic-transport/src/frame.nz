//! A single cluster envelope and opaque payload framed on one QUIC stream.
//! All integer fields are network byte order. A QUIC stream carries exactly
//! one message; its FIN marks the end of the message.

const std = @import("std");

pub const header_size = 8;

pub const Limits = struct {
    max_envelope_bytes: usize = 64 * 1024,
    max_payload_bytes: usize = 16 * 1024 * 1024,
};

pub const Message = struct {
    envelope: []const u8,
    payload: []const u8,
};

pub const Decoded = struct {
    message: Message,
    consumed: usize,
};

pub const Error = error{
    FrameTooLarge,
};

/// Encodes `[u32 envelope length][u32 payload length][envelope][payload]`.
pub fn encodeAlloc(allocator: std.mem.Allocator, message: Message, limits: Limits) (Error || std.mem.Allocator.Error)![]u8 {
    if (message.envelope.len > limits.max_envelope_bytes or message.envelope.len > std.math.maxInt(u32)) return error.FrameTooLarge;
    if (message.payload.len > limits.max_payload_bytes or message.payload.len > std.math.maxInt(u32)) return error.FrameTooLarge;
    const body_len = std.math.add(usize, message.envelope.len, message.payload.len) catch return error.FrameTooLarge;
    const total_len = std.math.add(usize, header_size, body_len) catch return error.FrameTooLarge;
    const encoded = try allocator.alloc(u8, total_len);
    std.mem.writeInt(u32, encoded[0..4], @intCast(message.envelope.len), .big);
    std.mem.writeInt(u32, encoded[4..8], @intCast(message.payload.len), .big);
    @memcpy(encoded[header_size..][0..message.envelope.len], message.envelope);
    @memcpy(encoded[header_size + message.envelope.len ..], message.payload);
    return encoded;
}

/// Returns null until the complete message has arrived. Slices borrow `bytes`.
pub fn decode(bytes: []const u8, limits: Limits) Error!?Decoded {
    if (bytes.len < header_size) return null;
    const envelope_len: usize = std.mem.readInt(u32, bytes[0..4], .big);
    const payload_len: usize = std.mem.readInt(u32, bytes[4..8], .big);
    if (envelope_len > limits.max_envelope_bytes or payload_len > limits.max_payload_bytes) return error.FrameTooLarge;
    if (envelope_len > bytes.len - header_size) return null;
    const payload_start = header_size + envelope_len;
    if (payload_len > bytes.len - payload_start) return null;
    const consumed = payload_start + payload_len;
    return .{
        .message = .{
            .envelope = bytes[header_size..payload_start],
            .payload = bytes[payload_start..consumed],
        },
        .consumed = consumed,
    };
}
