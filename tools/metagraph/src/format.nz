//! Physical constants and typed views for the Metadata Block format v0.6.

const std = @import("std");

pub const edge_bytes = 40;
pub const min_block_bytes = 4096;
pub const max_block_bytes = 1024 * 1024;
pub const max_block_code = 8;

pub const BodyFormat = enum(u8) {
    raw = 0,
    json = 1,
    cbor = 2,
    _,
};

pub const Edge = extern struct {
    value: u64,
    hash: [32]u8,
};

comptime {
    if (@sizeOf(Edge) != edge_bytes) @compileError("metadata Edge must be 40 bytes");
}

pub const HeaderValue = packed struct(u64) {
    edge_count: u16,
    data_size: u32,
    body_format: u8,
    flags: u8,
};

pub const ReferenceValue = packed struct(u64) {
    relation: u16,
    argument: u32,
    body_format: u8,
    flags: u8,
};

pub const Header = struct {
    edge_count: u16,
    data_size: u32,
    body_format: BodyFormat,
    flags: u8,

    pub fn blockCode(self: Header) !u4 {
        const code: u4 = @intCast(self.flags & 0x0f);
        if (self.flags >> 4 != 0) return error.InvalidBlockFlags;
        if (code > max_block_code) return error.InvalidBlockCode;
        return code;
    }

    pub fn physicalSize(self: Header) !usize {
        return physicalSizeForCode(try self.blockCode());
    }

    pub fn encodeValue(self: Header) u64 {
        return @bitCast(HeaderValue{
            .edge_count = self.edge_count,
            .data_size = self.data_size,
            .body_format = @backingInt(self.body_format),
            .flags = self.flags,
        });
    }

    pub fn decodeValue(value: u64) !Header {
        const raw: HeaderValue = @bitCast(value);
        return .{
            .edge_count = raw.edge_count,
            .data_size = raw.data_size,
            .body_format = try bodyFormatFrom(raw.body_format),
            .flags = raw.flags,
        };
    }
};

pub const Reference = struct {
    relation: u16,
    argument: u32,
    body_format: BodyFormat,
    flags: u8,

    pub fn blockCode(self: Reference) !u4 {
        const code: u4 = @intCast(self.flags & 0x0f);
        if (self.flags >> 4 != 0) return error.InvalidBlockFlags;
        if (code > max_block_code) return error.InvalidBlockCode;
        return code;
    }

    pub fn physicalSize(self: Reference) !usize {
        return physicalSizeForCode(try self.blockCode());
    }

    pub fn encodeValue(self: Reference) u64 {
        return @bitCast(ReferenceValue{
            .relation = self.relation,
            .argument = self.argument,
            .body_format = @backingInt(self.body_format),
            .flags = self.flags,
        });
    }

    pub fn decodeValue(value: u64) !Reference {
        const raw: ReferenceValue = @bitCast(value);
        return .{
            .relation = raw.relation,
            .argument = raw.argument,
            .body_format = try bodyFormatFrom(raw.body_format),
            .flags = raw.flags,
        };
    }
};

pub const NodeRef = struct {
    hash: [32]u8,
    body_format: BodyFormat = .json,
    block_code: u4 = 0,
};

pub fn physicalSizeForCode(code: u4) usize {
    return @as(usize, min_block_bytes) << @intCast(code);
}

pub fn blockCodeForLength(length: usize) !u4 {
    var code: u4 = 0;
    while (physicalSizeForCode(code) < length) : (code += 1) {
        if (code == max_block_code) return error.BlockTooLarge;
    }
    return code;
}

pub fn chooseBlockCode(edge_count: usize, data_size: usize) !u4 {
    const edges = std.math.mul(usize, edge_count, edge_bytes) catch return error.BlockTooLarge;
    const used = std.math.add(usize, edges, data_size) catch return error.BlockTooLarge;
    return blockCodeForLength(used);
}

pub fn bodyFormatFrom(value: u8) !BodyFormat {
    return switch (value) {
        0 => .raw,
        1 => .json,
        2 => .cbor,
        else => error.UnsupportedBodyFormat,
    };
}

pub fn sha256(bytes: []const u8) [32]u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return hash;
}

pub fn hashHex(allocator: std.mem.Allocator, hash: [32]u8) ![]u8 {
    const output = try allocator.alloc(u8, 64);
    const alphabet = "0123456789abcdef";
    for (hash, 0..) |byte, index| {
        output[index * 2] = alphabet[byte >> 4];
        output[index * 2 + 1] = alphabet[byte & 0x0f];
    }
    return output;
}

pub fn parseHashHex(text: []const u8) ![32]u8 {
    var value = text;
    if (std.mem.startsWith(u8, value, "sha256:")) value = value[7..];
    if (value.len != 64) return error.InvalidHash;
    var hash: [32]u8 = undefined;
    for (&hash, 0..) |*byte, index| {
        byte.* = try std.fmt.parseInt(u8, value[index * 2 ..][0..2], 16);
    }
    return hash;
}

test "header and reference values match the little-endian contract" {
    const header = Header{
        .edge_count = 3,
        .data_size = 1234,
        .body_format = .json,
        .flags = 0x02,
    };
    const value = header.encodeValue();
    try std.testing.expectEqual(@as(u64, 3), value & 0xffff);
    try std.testing.expectEqual(@as(u64, 1234), (value >> 16) & 0xffffffff);
    try std.testing.expectEqual(@as(u64, 1), (value >> 48) & 0xff);
    try std.testing.expectEqual(@as(u64, 2), (value >> 56) & 0xff);
    try std.testing.expectEqual(header, try Header.decodeValue(value));

    const reference = Reference{
        .relation = 2,
        .argument = 99,
        .body_format = .raw,
        .flags = 0x03,
    };
    const reference_value = reference.encodeValue();
    try std.testing.expectEqual(@as(u64, 2), reference_value & 0xffff);
    try std.testing.expectEqual(@as(u64, 99), (reference_value >> 16) & 0xffffffff);
    try std.testing.expectEqual(@as(u64, 0), (reference_value >> 48) & 0xff);
    try std.testing.expectEqual(@as(u64, 3), (reference_value >> 56) & 0xff);
    try std.testing.expectEqual(reference, try Reference.decodeValue(reference_value));
}

test "block codes and hashes are validated" {
    try std.testing.expectEqual(@as(u4, 0), try blockCodeForLength(0));
    try std.testing.expectEqual(@as(u4, 0), try blockCodeForLength(4096));
    try std.testing.expectEqual(@as(u4, 1), try blockCodeForLength(4097));
    try std.testing.expectEqual(@as(u4, 8), try blockCodeForLength(max_block_bytes));
    try std.testing.expectError(error.BlockTooLarge, blockCodeForLength(max_block_bytes + 1));
    try std.testing.expectError(error.InvalidBlockFlags, (Header{
        .edge_count = 1,
        .data_size = 0,
        .body_format = .raw,
        .flags = 0x10,
    }).blockCode());

    const hash = sha256("metadata");
    const hex = try hashHex(std.testing.allocator, hash);
    defer std.testing.allocator.free(hex);
    try std.testing.expectEqualSlices(u8, &hash, &(try parseHashHex(hex)));
    const prefixed = try std.fmt.allocPrint(std.testing.allocator, "sha256:{s}", .{hex});
    defer std.testing.allocator.free(prefixed);
    try std.testing.expectEqualSlices(u8, &hash, &(try parseHashHex(prefixed)));
}
