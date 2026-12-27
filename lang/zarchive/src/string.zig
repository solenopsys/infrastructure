const std = @import("std");
const rel = @import("rel_ptr.zig");

/// Native UTF-8 string wrapper that archives to `ArchivedString`
/// with 7-byte Small String Optimization (SSO) and UTF-8 validation.
pub const String = struct {
    pub const zarchive_kind = .string;

    bytes: []const u8,

    pub inline fn from(s: []const u8) String {
        return .{ .bytes = s };
    }

    pub inline fn slice(self: String) []const u8 {
        return self.bytes;
    }
};

/// 8-byte archived UTF-8 string with Small String Optimization (SSO), modeled after rkyv.
///
/// Layout (8 bytes, align 4):
/// - Inline (`len <= 7`): `raw[0..len]` = UTF-8 bytes, `raw[7]` = `len` (high bit 0).
/// - Out-of-line (`len >= 8`): `raw[0..4]` = `RelPtr(u8)`, `raw[4..8]` = `Le(u32)` with high bit 1 (`len | 0x8000_0000`).
///
/// Because out-of-line strings use a `RelPtr`, always access via `*const ArchivedString`.
pub const ArchivedString = extern struct {
    raw: [8]u8 align(4),

    pub const inline_capacity: usize = 7;
    pub const max_out_of_line_len: usize = 0x7FFF_FFFF;

    pub inline fn isInline(self: *const ArchivedString) bool {
        return (self.raw[7] & 0x80) == 0;
    }

    pub inline fn len(self: *const ArchivedString) usize {
        if (self.isInline()) {
            return self.raw[7];
        }
        const raw_len = std.mem.readInt(u32, self.raw[4..8], .little);
        return @intCast(raw_len & 0x7FFF_FFFF);
    }

    pub inline fn isEmpty(self: *const ArchivedString) bool {
        return self.len() == 0;
    }

    /// Returns a zero-copy UTF-8 slice (either inline inside `self` or via `RelPtr`).
    pub inline fn str(self: *const ArchivedString) []const u8 {
        if (self.isInline()) {
            return self.raw[0..self.raw[7]];
        }
        const raw_len = std.mem.readInt(u32, self.raw[4..8], .little);
        const n: usize = @intCast(raw_len & 0x7FFF_FFFF);
        const rp: *const rel.RelPtr(u8) = @ptrCast(@alignCast(&self.raw[0]));
        return rp.resolveMany()[0..n];
    }

    pub inline fn eql(self: *const ArchivedString, other: []const u8) bool {
        return std.mem.eql(u8, self.str(), other);
    }

    /// Writes an inline string into `dst` (caller guarantees `s.len <= inline_capacity`).
    pub inline fn writeInline(dst: *ArchivedString, s: []const u8) void {
        dst.raw = .{ 0, 0, 0, 0, 0, 0, 0, @intCast(s.len) };
        if (s.len > 0) {
            @memcpy(dst.raw[0..s.len], s);
        }
    }

    /// Writes an out-of-line string into `dst` using a precomputed relative offset.
    pub inline fn writeOutOfLine(dst: *ArchivedString, off: i32, s_len: usize) void {
        const rp = rel.RelPtr(u8).fromOffset(off);
        const tagged_len: u32 = @as(u32, @intCast(s_len)) | 0x8000_0000;
        @memcpy(dst.raw[0..4], std.mem.asBytes(&rp));
        std.mem.writeInt(u32, dst.raw[4..8], tagged_len, .little);
    }
};
