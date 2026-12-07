//! Small DER element reader shared by P2P key and identity codecs.
//! Length and bounds validation is delegated to Zig's ASN.1 DER decoder.

const std = @import("std");
const asn1 = std.crypto.codecs.asn1;

pub const Error = error{ Truncated, InvalidTag, InvalidDer };

pub const Element = struct {
    payload: []const u8,
    next: usize,
};

/// Read one single-byte-tag DER element at `pos`, returning its payload and
/// the offset after it. All callers here use the standard one-byte X.509 tags.
pub fn readTlv(data: []const u8, pos: usize, expected_tag: u8) Error!Element {
    if (pos >= data.len) return error.Truncated;
    if (data[pos] != expected_tag) return error.InvalidTag;
    const index = std.math.cast(u32, pos) orelse return error.InvalidDer;
    const parsed = asn1.Element.decode(data, index) catch return error.InvalidDer;
    const start: usize = parsed.slice.start;
    const end: usize = parsed.slice.end;
    return .{ .payload = data[start..end], .next = end };
}

test "readTlv validates DER lengths and returns payload" {
    const sequence = [_]u8{ 0x30, 0x03, 0x02, 0x01, 0x09 };
    const parsed = try readTlv(&sequence, 0, 0x30);
    try std.testing.expectEqual(@as(usize, sequence.len), parsed.next);
    try std.testing.expectEqualSlices(u8, &.{ 0x02, 0x01, 0x09 }, parsed.payload);
    try std.testing.expectError(error.InvalidTag, readTlv(&sequence, 0, 0x04));
    try std.testing.expectError(error.InvalidDer, readTlv(&.{ 0x30, 0x04, 0x02 }, 0, 0x30));
}
