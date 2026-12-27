//! zarchive: rkyv-inspired zero-copy serialization for Zig.
//!
//! Uses Zig `comptime` type reflection (`@typeInfo`, `@Struct`, `@Union`) instead of
//! proc-macros/derives to generate portable `extern`-layout archived types with relative pointers.
//!
//! Core guarantees:
//! - Total zero-copy access: `access(T, bytes)` validates and returns `*const Archived(T)` in-place.
//! - Relocatable buffers: relative 32-bit offsets allow moving/mmapping buffers anywhere in memory.
//! - Schema metadata: structs may declare `pub const schema = .{ .version = ..., .fields = ... }`
//!   for deterministic ordinal-ordered layout and compile-time schema fingerprinting.

const std = @import("std");

pub const rel_ptr = @import("rel_ptr.zig");
pub const string = @import("string.zig");
pub const containers = @import("containers.zig");
pub const archive = @import("archive.zig");
pub const writer = @import("writer.zig");
pub const validate = @import("validate.zig");
pub const deser = @import("deserialize.zig");

pub const Le = rel_ptr.Le;
pub const ArchivedBool = rel_ptr.ArchivedBool;
pub const ArchivedEnum = rel_ptr.ArchivedEnum;
pub const RelPtr = rel_ptr.RelPtr;
pub const ArchivedSlice = rel_ptr.ArchivedSlice;
pub const ArchivedBox = rel_ptr.ArchivedBox;
pub const ArchivedOption = rel_ptr.ArchivedOption;

pub const String = string.String;
pub const ArchivedString = string.ArchivedString;

pub const Entry = containers.Entry;
pub const HashMap = containers.HashMap;
pub const OrderedMap = containers.OrderedMap;
pub const BTreeMap = containers.OrderedMap;
pub const ArchivedHashMap = containers.ArchivedHashMap;
pub const ArchivedOrderedMap = containers.ArchivedOrderedMap;
pub const ArchivedBTreeMap = containers.ArchivedOrderedMap;

pub const Archived = archive.Archived;
pub const ArchivedUnion = archive.ArchivedUnion;
pub const Resolver = archive.Resolver;
pub const schemaVersion = archive.schemaVersion;
pub const schemaHash = archive.schemaHash;

pub const AlignedBuffer = writer.AlignedBuffer;
pub const Serializer = writer.Serializer;
pub const SerializeError = writer.SerializeError;
pub const ValidateError = validate.ValidateError;
pub const deserialize = deser.deserialize;

pub const header_magic = [4]u8{ 'Z', 'A', 'R', 'C' };

/// Optional 16-byte archive header (preserves 16-byte alignment of payload).
pub const Header = extern struct {
    magic: [4]u8,
    version: Le(u32),
    schema_hash: Le(u64),

    pub fn init(comptime T: type) Header {
        return .{
            .magic = header_magic,
            .version = Le(u32).from(schemaVersion(T)),
            .schema_hash = Le(u64).from(schemaHash(T)),
        };
    }

    pub fn check(self: *const Header, comptime T: type) ValidateError!void {
        if (!std.mem.eql(u8, &self.magic, &header_magic)) return error.InvalidHeader;
        if (self.version.get() != schemaVersion(T)) return error.SchemaMismatch;
        if (self.schema_hash.get() != schemaHash(T)) return error.SchemaMismatch;
    }
};

/// Serializes `value` into a freshly allocated 16-byte aligned buffer.
/// The root `Archived(T)` resides at the end of the buffer (rkyv convention).
pub fn serialize(
    comptime T: type,
    allocator: std.mem.Allocator,
    value: T,
) SerializeError!AlignedBuffer {
    var ser = Serializer.init(allocator);
    errdefer ser.deinit();
    _ = try ser.serializeRoot(T, value);
    return ser.toOwnedBuffer();
}

/// Serializes `value` into an existing `AlignedBuffer` (resetting its length to 0,
/// preserving capacity for zero-allocation repeated serialization in hot loops).
pub fn serializeInto(
    comptime T: type,
    buf: *AlignedBuffer,
    value: T,
) SerializeError![]align(16) const u8 {
    buf.reset();
    var ser = Serializer{ .buf = buf.* };
    defer buf.* = ser.buf;
    _ = try ser.serializeRoot(T, value);
    return ser.buf.bytes();
}

/// Serializes `value` prefixed with a 16-byte `Header` containing magic,
/// schema version, and compile-time `schemaHash(T)`.
pub fn serializeWithHeader(
    comptime T: type,
    allocator: std.mem.Allocator,
    value: T,
) SerializeError!AlignedBuffer {
    var ser = Serializer.init(allocator);
    errdefer ser.deinit();
    const hdr = Header.init(T);
    _ = try ser.buf.writeBytes(std.mem.asBytes(&hdr));
    _ = try ser.serializeRoot(T, value);
    return ser.toOwnedBuffer();
}

/// O(1) unchecked zero-copy access to the archived root in a trusted, properly aligned buffer.
pub inline fn accessUnchecked(comptime T: type, bytes: []const u8) *const Archived(T) {
    const ArchT = Archived(T);
    const root_pos = bytes.len - @sizeOf(ArchT);
    return @ptrCast(@alignCast(bytes.ptr + root_pos));
}

/// Validates `bytes` and returns a zero-copy pointer to `Archived(T)`.
pub fn access(comptime T: type, bytes: []const u8) ValidateError!*const Archived(T) {
    const root_pos = try validate.validateRoot(T, bytes);
    return @ptrCast(@alignCast(bytes.ptr + root_pos));
}

/// Validates the 16-byte `Header` (magic, version, schema hash) and the archived payload,
/// returning a zero-copy pointer to `Archived(T)`.
pub fn accessWithHeader(comptime T: type, bytes: []const u8) ValidateError!*const Archived(T) {
    if (bytes.len < @sizeOf(Header)) return error.BufferTooSmall;
    const addr = @intFromPtr(bytes.ptr);
    if (addr & (@alignOf(Header) - 1) != 0) return error.MisalignedBuffer;

    const hdr: *const Header = @ptrCast(@alignCast(bytes.ptr));
    try hdr.check(T);

    const payload = bytes[@sizeOf(Header)..];
    return access(T, payload);
}
