//! WT peer identity and Cap'n Proto public-key encoding.

const std = @import("std");
const capnp = @import("capnp.zig");
const schema = @import("../schema/generated.zig");

pub const KeyType = enum(i32) {
    RSA = 0,
    ED25519 = 1,
    SECP256K1 = 2,
    ECDSA = 3,
    CURVE25519 = 4,
};

pub const PublicKey = struct {
    type: KeyType = .RSA,
    data: ?[]const u8 = null,

    pub fn encode(self: *const PublicKey, allocator: std.mem.Allocator) (capnp.Error || std.mem.Allocator.Error)![]const u8 {
        var out = try capnp.Builder.init(allocator, schema.PublicKey.data_words, schema.PublicKey.pointer_words);
        defer out.deinit();
        const root = out.root();
        out.setU16(root, 0, @intCast(@intFromEnum(self.type)));
        if (self.data) |bytes| try out.setData(root, 0, bytes);
        return out.finish();
    }
};

pub const PublicKeyReader = struct {
    key_type: KeyType = .RSA,
    data: []const u8 = &.{},

    pub fn init(wire: []const u8) error{InvalidPublicKey}!PublicKeyReader {
        var message = capnp.Reader.init(wire) catch return error.InvalidPublicKey;
        const root = message.root() catch return error.InvalidPublicKey;
        const raw_type = message.getU16(root, 0) catch return error.InvalidPublicKey;
        const key_type: KeyType = switch (raw_type) {
            0 => .RSA,
            1 => .ED25519,
            2 => .SECP256K1,
            3 => .ECDSA,
            4 => .CURVE25519,
            else => return error.InvalidPublicKey,
        };
        const data = (message.getData(root, 0) catch return error.InvalidPublicKey) orelse return error.InvalidPublicKey;
        return .{ .key_type = key_type, .data = data };
    }

    pub fn getType(self: *const PublicKeyReader) KeyType {
        return self.key_type;
    }

    pub fn getData(self: *const PublicKeyReader) []const u8 {
        return self.data;
    }
};

pub const ParseError = error{
    InvalidPeerId,
    InvalidChar,
    BufferTooSmall,
};

const base58_alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";

pub const PeerId = struct {
    /// WT peer IDs are SHA-256 digests of the Cap’n Proto PublicKey record.
    bytes: [32]u8 = undefined,
    len: u8 = 32,

    pub fn fromPublicKey(allocator: std.mem.Allocator, key: *PublicKey) !PeerId {
        const encoded_key = try key.encode(allocator);
        defer allocator.free(encoded_key);

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(encoded_key, &digest, .{});
        return .{ .bytes = digest };
    }

    pub fn fromBytes(src: []const u8) ParseError!PeerId {
        if (src.len != 32) return error.InvalidPeerId;
        var result: PeerId = .{};
        @memcpy(&result.bytes, src);
        return result;
    }

    /// Creates a random WT peer identifier.
    pub fn random() !PeerId {
        var bytes: [32]u8 = undefined;
        const builtin = @import("builtin");
        if (builtin.link_libc) {
            std.c.arc4random_buf(&bytes, bytes.len);
        } else if (builtin.os.tag == .linux) {
            var offset: usize = 0;
            while (offset < bytes.len) {
                const rc = std.os.linux.getrandom(bytes[offset..].ptr, bytes.len - offset, 0);
                const errno = std.posix.errno(rc);
                if (errno == .SUCCESS) {
                    offset += @intCast(rc);
                } else if (errno != .INTR) {
                    return error.RandomUnavailable;
                }
            }
        } else {
            @compileError("PeerId.random requires libc or Linux getrandom");
        }
        return .{ .bytes = bytes };
    }

    pub fn toBytes(self: *const PeerId, dest: []u8) ParseError![]const u8 {
        if (dest.len < self.len) return error.BufferTooSmall;
        @memcpy(dest[0..self.len], self.bytes[0..self.len]);
        return dest[0..self.len];
    }

    pub fn toBytesLen(self: *const PeerId) usize {
        return self.len;
    }

    pub fn eql(self: *const PeerId, other: *const PeerId) bool {
        return self.len == other.len and std.mem.eql(u8, self.bytes[0..self.len], other.bytes[0..other.len]);
    }

    pub fn toBase58(self: *const PeerId, dest: []u8) ParseError![]const u8 {
        return encodeBase58(&self.bytes, dest);
    }

    pub fn toBase58Len(self: *const PeerId) usize {
        var scratch: [96]u8 = undefined;
        return (encodeBase58(&self.bytes, &scratch) catch unreachable).len;
    }

    pub fn fromString(allocator: std.mem.Allocator, text: []const u8) (ParseError || std.mem.Allocator.Error)!PeerId {
        _ = allocator;
        return fromBase58(text);
    }

    pub fn fromBase58(text: []const u8) ParseError!PeerId {
        var decoded: [128]u8 = undefined;
        const bytes = try decodeBase58(text, &decoded);
        return fromBytes(bytes);
    }
};

fn encodeBase58(src: []const u8, dest: []u8) ParseError![]const u8 {
    var digits: [128]u8 = @splat(0);
    const digit_cap = (src.len * 138) / 100 + 1;
    var used: usize = 0;
    var zeroes: usize = 0;
    while (zeroes < src.len and src[zeroes] == 0) : (zeroes += 1) {}
    for (src[zeroes..]) |byte| {
        var carry: u32 = byte;
        var j: usize = 0;
        var k = digit_cap;
        while (j < used or carry != 0) : (j += 1) {
            if (k == 0) return error.BufferTooSmall;
            k -= 1;
            carry += 256 * @as(u32, digits[k]);
            digits[k] = @truncate(carry % 58);
            carry /= 58;
        }
        used = digit_cap - k;
    }
    const leading_digits = digit_cap - used;
    const needed = zeroes + used;
    if (dest.len < needed) return error.BufferTooSmall;
    @memset(dest[0..zeroes], '1');
    for (0..used) |i| dest[zeroes + i] = base58_alphabet[digits[leading_digits + i]];
    return dest[0..needed];
}

fn decodeBase58(src: []const u8, dest: []u8) ParseError![]const u8 {
    var bytes: [128]u8 = @splat(0);
    const byte_cap = (src.len * 733) / 1000 + 1;
    var used: usize = 0;
    var zeroes: usize = 0;
    while (zeroes < src.len and src[zeroes] == '1') : (zeroes += 1) {}
    for (src[zeroes..]) |char| {
        const digit = std.mem.indexOfScalar(u8, base58_alphabet, char) orelse return error.InvalidChar;
        var carry: u32 = @intCast(digit);
        var j: usize = 0;
        var k = byte_cap;
        while (j < used or carry != 0) : (j += 1) {
            if (k == 0) return error.InvalidPeerId;
            k -= 1;
            carry += 58 * @as(u32, bytes[k]);
            bytes[k] = @truncate(carry & 0xff);
            carry >>= 8;
        }
        used = byte_cap - k;
    }
    const leading = byte_cap - used;
    const length = zeroes + used;
    if (length > dest.len) return error.BufferTooSmall;
    @memset(dest[0..zeroes], 0);
    @memcpy(dest[zeroes..length], bytes[leading..byte_cap]);
    return dest[0..length];
}

test "peer id byte and base58 round trips" {
    const peer = try PeerId.random();
    var bytes: [128]u8 = undefined;
    const encoded = try peer.toBytes(&bytes);
    const decoded = try PeerId.fromBytes(encoded);
    try std.testing.expect(peer.eql(&decoded));
    var base58: [96]u8 = undefined;
    const text = try peer.toBase58(&base58);
    const parsed = try PeerId.fromBase58(text);
    try std.testing.expect(peer.eql(&parsed));
}
