const std = @import("std");

/// Portable canonical little-endian primitive wrapper.
/// On little-endian hosts, `get()` compiles down to a single load with zero overhead.
pub fn Le(comptime T: type) type {
    const info = @typeInfo(T);
    const RawInt = switch (info) {
        .int => T,
        .float => |f| @Int(.unsigned, f.bits),
        else => @compileError("Le only supports int and float types, got " ++ @typeName(T)),
    };

    return extern struct {
        raw: RawInt,

        const Self = @This();
        pub const Native = T;

        pub inline fn from(value: T) Self {
            const bits: RawInt = switch (info) {
                .int => value,
                .float => @bitCast(value),
                else => unreachable,
            };
            return .{ .raw = std.mem.nativeToLittle(RawInt, bits) };
        }

        pub inline fn get(self: Self) T {
            const bits = std.mem.littleToNative(RawInt, self.raw);
            return switch (info) {
                .int => bits,
                .float => @bitCast(bits),
                else => unreachable,
            };
        }

        pub inline fn set(self: *Self, value: T) void {
            self.* = Self.from(value);
        }
    };
}

/// Archived boolean stored as a single byte (0 = false, 1 = true).
/// Avoids UB on untrusted buffers by validating raw <= 1 before reading.
pub const ArchivedBool = extern struct {
    raw: u8,

    pub inline fn from(value: bool) ArchivedBool {
        return .{ .raw = @intFromBool(value) };
    }

    pub inline fn get(self: ArchivedBool) bool {
        return self.raw != 0;
    }

    pub inline fn isValid(self: ArchivedBool) bool {
        return self.raw <= 1;
    }
};

/// Rounds an integer tag type up to the smallest extern-compatible bit width (8/16/32/64).
pub fn ExternInt(comptime IntT: type) type {
    const info = @typeInfo(IntT).int;
    const bits: u16 = if (info.bits <= 8)
        8
    else if (info.bits <= 16)
        16
    else if (info.bits <= 32)
        32
    else if (info.bits <= 64)
        64
    else
        @compileError("Unsupported tag integer width: " ++ @typeName(IntT));
    return @Int(info.signedness, bits);
}

/// Archived enum stored as its canonical little-endian extern-compatible tag integer.
pub fn ArchivedEnum(comptime E: type) type {
    const info = @typeInfo(E).@"enum";
    const TagInt = info.tag_type;
    const WireInt = ExternInt(TagInt);
    const StoredTag = if (@sizeOf(WireInt) == 1) WireInt else Le(WireInt);

    return extern struct {
        raw: StoredTag,

        const Self = @This();
        pub const Native = E;

        pub inline fn from(value: E) Self {
            const int_val: WireInt = @intCast(@intFromEnum(value));
            return .{
                .raw = if (@sizeOf(WireInt) == 1) int_val else StoredTag.from(int_val),
            };
        }

        pub inline fn rawInt(self: Self) WireInt {
            return if (@sizeOf(WireInt) == 1) self.raw else self.raw.get();
        }

        pub inline fn getUnchecked(self: Self) E {
            return @enumFromInt(@as(TagInt, @intCast(self.rawInt())));
        }

        pub fn isValid(self: Self) bool {
            const val = self.rawInt();
            inline for (info.field_values) |fv| {
                if (val == fv) return true;
            }
            return info.mode == .nonexhaustive;
        }

        pub fn get(self: Self) error{InvalidEnumTag}!E {
            if (!self.isValid()) return error.InvalidEnumTag;
            return @enumFromInt(@as(TagInt, @intCast(self.rawInt())));
        }
    };
}

/// Relative pointer storing a signed 32-bit byte offset from its own address.
///
/// IMPORTANT: Because offsets are relative to the address of `RelPtr` itself,
/// values containing a `RelPtr` must always be accessed by pointer (`*const Self`)
/// directly inside the archive buffer, never copied by value onto the stack.
pub fn RelPtr(comptime T: type) type {
    return extern struct {
        offset: Le(i32),

        const Self = @This();
        pub const Pointee = T;

        pub fn computeOffset(from_pos: usize, to_pos: usize) error{OffsetOverflow}!i32 {
            const diff: i128 = @as(i128, @intCast(to_pos)) - @as(i128, @intCast(from_pos));
            if (diff < std.math.minInt(i32) or diff > std.math.maxInt(i32)) {
                return error.OffsetOverflow;
            }
            return @intCast(diff);
        }

        pub inline fn fromOffset(off: i32) Self {
            return .{ .offset = Le(i32).from(off) };
        }

        pub inline fn rawOffset(self: *const Self) i32 {
            return self.offset.get();
        }

        /// Computes target buffer offset from the known buffer position of this pointer.
        pub fn targetPos(self: *const Self, self_pos: usize) error{OutOfBounds}!usize {
            const target: i128 = @as(i128, @intCast(self_pos)) + @as(i128, self.offset.get());
            if (target < 0 or target > std.math.maxInt(usize)) {
                return error.OutOfBounds;
            }
            return @intCast(target);
        }

        /// Zero-copy resolution to a typed pointer inside the same buffer.
        pub inline fn resolve(self: *const Self) *const T {
            const base: usize = @intFromPtr(self);
            const signed_off: isize = @intCast(self.offset.get());
            const addr: usize = base +% @as(usize, @bitCast(signed_off));
            return @ptrFromInt(addr);
        }

        /// Zero-copy resolution to a many-item pointer inside the same buffer.
        pub inline fn resolveMany(self: *const Self) [*]const T {
            const base: usize = @intFromPtr(self);
            const signed_off: isize = @intCast(self.offset.get());
            const addr: usize = base +% @as(usize, @bitCast(signed_off));
            return @ptrFromInt(addr);
        }
    };
}

/// Archived slice (also used for UTF-8 strings `[]const u8`).
/// Total size: 8 bytes (4-byte RelPtr + 4-byte length).
pub fn ArchivedSlice(comptime T: type) type {
    return extern struct {
        ptr: RelPtr(T),
        len: Le(u32),

        const Self = @This();
        pub const Elem = T;

        pub inline fn lenNative(self: *const Self) usize {
            return @intCast(self.len.get());
        }

        pub inline fn isEmpty(self: *const Self) bool {
            return self.len.get() == 0;
        }

        /// Returns a zero-copy slice directly referencing bytes in the archive buffer.
        pub inline fn slice(self: *const Self) []const T {
            const n = self.lenNative();
            if (n == 0) return &.{};
            return self.ptr.resolveMany()[0..n];
        }

        /// Convenience alias for `slice()` when `T == u8`.
        pub inline fn str(self: *const Self) []const u8 {
            comptime {
                if (T != u8) @compileError("str() is only available on ArchivedSlice(u8)");
            }
            return self.slice();
        }

        pub inline fn at(self: *const Self, index: usize) *const T {
            return &self.slice()[index];
        }
    };
}

/// Archived single-item pointer (`*const T` / `*T`).
pub fn ArchivedBox(comptime T: type) type {
    return extern struct {
        ptr: RelPtr(T),

        const Self = @This();
        pub const Child = T;

        pub inline fn get(self: *const Self) *const T {
            return self.ptr.resolve();
        }
    };
}

/// Archived optional (`?T`) with explicit C-ABI layout.
pub fn ArchivedOption(comptime T: type) type {
    return extern struct {
        tag: u8,
        value: T,

        const Self = @This();
        pub const Child = T;

        pub inline fn isSome(self: *const Self) bool {
            return self.tag == 1;
        }

        pub inline fn isNone(self: *const Self) bool {
            return self.tag == 0;
        }

        pub inline fn isValidTag(self: *const Self) bool {
            return self.tag <= 1;
        }

        /// Returns a pointer to the inner archived value (never copies, preserving RelPtrs).
        pub inline fn get(self: *const Self) ?*const T {
            if (self.tag == 0) return null;
            return &self.value;
        }
    };
}
