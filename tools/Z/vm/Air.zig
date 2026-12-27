//! Straight-line typed instructions with Zig AIR reference encoding.
const std = @import("std");
const assert = std.debug.assert;
const InternPool = @import("InternPool.zig");
const Type = @import("Type.zig");
const Value = @import("Value.zig");
pub const Liveness = @import("Air/Liveness.zig");
const Air = @This();

instructions: std.ArrayList(Inst) = .empty,
pool: InternPool = .{},

pub const Inst = struct {
    tag: enum { arg, add_wrap, sub_wrap, mul_wrap, ret },
    ty: Type,
    operands: [2]Ref = .{ .none, .none },

    pub const Index = enum(u32) {
        _,

        pub fn unwrap(index: Index) union(enum) { ref: Inst.Ref, target: u31 } {
            const low_index: u31 = @truncate(@backingInt(index));
            return switch (@as(u1, @intCast(@backingInt(index) >> 31))) {
                0 => .{ .ref = @fromBackingInt(@intCast(@as(u32, 1 << 31) | low_index)) },
                1 => .{ .target = low_index },
            };
        }

        pub fn toRef(index: Index) Inst.Ref {
            return index.unwrap().ref;
        }

        pub fn fromTargetIndex(index: u31) Index {
            return @fromBackingInt(@intCast((1 << 31) | @as(u32, index)));
        }

        pub fn toTargetIndex(index: Index) u31 {
            return index.unwrap().target;
        }

        pub fn format(index: Index, w: *std.Io.Writer) std.Io.Writer.Error!void {
            try w.writeByte('%');
            switch (index.unwrap()) {
                .ref => {},
                .target => try w.writeByte('t'),
            }
            try w.print("{d}", .{@as(u31, @truncate(@backingInt(index)))});
        }
    };

    /// Either a reference to a value stored in the InternPool, or a reference to an AIR instruction.
    /// The most-significant bit of the value is a tag bit. This bit is 1 if the value represents an
    /// instruction index and 0 if it represents an InternPool index.
    ///
    /// The ref `none` is an exception: it has the tag bit set but refers to the InternPool.
    pub const Ref = enum(u32) {
        u0_type = @backingInt(InternPool.Index.u0_type),
        u1_type = @backingInt(InternPool.Index.u1_type),
        u8_type = @backingInt(InternPool.Index.u8_type),
        i8_type = @backingInt(InternPool.Index.i8_type),
        u16_type = @backingInt(InternPool.Index.u16_type),
        i16_type = @backingInt(InternPool.Index.i16_type),
        u29_type = @backingInt(InternPool.Index.u29_type),
        u32_type = @backingInt(InternPool.Index.u32_type),
        i32_type = @backingInt(InternPool.Index.i32_type),
        u64_type = @backingInt(InternPool.Index.u64_type),
        i64_type = @backingInt(InternPool.Index.i64_type),
        u80_type = @backingInt(InternPool.Index.u80_type),
        u128_type = @backingInt(InternPool.Index.u128_type),
        i128_type = @backingInt(InternPool.Index.i128_type),
        u256_type = @backingInt(InternPool.Index.u256_type),
        usize_type = @backingInt(InternPool.Index.usize_type),
        isize_type = @backingInt(InternPool.Index.isize_type),
        c_char_type = @backingInt(InternPool.Index.c_char_type),
        c_short_type = @backingInt(InternPool.Index.c_short_type),
        c_ushort_type = @backingInt(InternPool.Index.c_ushort_type),
        c_int_type = @backingInt(InternPool.Index.c_int_type),
        c_uint_type = @backingInt(InternPool.Index.c_uint_type),
        c_long_type = @backingInt(InternPool.Index.c_long_type),
        c_ulong_type = @backingInt(InternPool.Index.c_ulong_type),
        c_longlong_type = @backingInt(InternPool.Index.c_longlong_type),
        c_ulonglong_type = @backingInt(InternPool.Index.c_ulonglong_type),
        c_longdouble_type = @backingInt(InternPool.Index.c_longdouble_type),
        f16_type = @backingInt(InternPool.Index.f16_type),
        f32_type = @backingInt(InternPool.Index.f32_type),
        f64_type = @backingInt(InternPool.Index.f64_type),
        f80_type = @backingInt(InternPool.Index.f80_type),
        f128_type = @backingInt(InternPool.Index.f128_type),
        anyopaque_type = @backingInt(InternPool.Index.anyopaque_type),
        bool_type = @backingInt(InternPool.Index.bool_type),
        void_type = @backingInt(InternPool.Index.void_type),
        type_type = @backingInt(InternPool.Index.type_type),
        anyerror_type = @backingInt(InternPool.Index.anyerror_type),
        comptime_int_type = @backingInt(InternPool.Index.comptime_int_type),
        comptime_float_type = @backingInt(InternPool.Index.comptime_float_type),
        noreturn_type = @backingInt(InternPool.Index.noreturn_type),
        anyframe_type = @backingInt(InternPool.Index.anyframe_type),
        null_type = @backingInt(InternPool.Index.null_type),
        undefined_type = @backingInt(InternPool.Index.undefined_type),
        enum_literal_type = @backingInt(InternPool.Index.enum_literal_type),
        ptr_usize_type = @backingInt(InternPool.Index.ptr_usize_type),
        ptr_const_comptime_int_type = @backingInt(InternPool.Index.ptr_const_comptime_int_type),
        manyptr_u8_type = @backingInt(InternPool.Index.manyptr_u8_type),
        manyptr_const_u8_type = @backingInt(InternPool.Index.manyptr_const_u8_type),
        manyptr_const_u8_sentinel_0_type = @backingInt(InternPool.Index.manyptr_const_u8_sentinel_0_type),
        slice_const_u8_type = @backingInt(InternPool.Index.slice_const_u8_type),
        slice_const_u8_sentinel_0_type = @backingInt(InternPool.Index.slice_const_u8_sentinel_0_type),
        manyptr_const_slice_const_u8_type = @backingInt(InternPool.Index.manyptr_const_slice_const_u8_type),
        slice_const_slice_const_u8_type = @backingInt(InternPool.Index.slice_const_slice_const_u8_type),
        optional_type_type = @backingInt(InternPool.Index.optional_type_type),
        manyptr_const_type_type = @backingInt(InternPool.Index.manyptr_const_type_type),
        slice_const_type_type = @backingInt(InternPool.Index.slice_const_type_type),
        vector_8_i8_type = @backingInt(InternPool.Index.vector_8_i8_type),
        vector_16_i8_type = @backingInt(InternPool.Index.vector_16_i8_type),
        vector_32_i8_type = @backingInt(InternPool.Index.vector_32_i8_type),
        vector_64_i8_type = @backingInt(InternPool.Index.vector_64_i8_type),
        vector_1_u8_type = @backingInt(InternPool.Index.vector_1_u8_type),
        vector_2_u8_type = @backingInt(InternPool.Index.vector_2_u8_type),
        vector_4_u8_type = @backingInt(InternPool.Index.vector_4_u8_type),
        vector_8_u8_type = @backingInt(InternPool.Index.vector_8_u8_type),
        vector_16_u8_type = @backingInt(InternPool.Index.vector_16_u8_type),
        vector_32_u8_type = @backingInt(InternPool.Index.vector_32_u8_type),
        vector_64_u8_type = @backingInt(InternPool.Index.vector_64_u8_type),
        vector_2_i16_type = @backingInt(InternPool.Index.vector_2_i16_type),
        vector_4_i16_type = @backingInt(InternPool.Index.vector_4_i16_type),
        vector_8_i16_type = @backingInt(InternPool.Index.vector_8_i16_type),
        vector_16_i16_type = @backingInt(InternPool.Index.vector_16_i16_type),
        vector_32_i16_type = @backingInt(InternPool.Index.vector_32_i16_type),
        vector_4_u16_type = @backingInt(InternPool.Index.vector_4_u16_type),
        vector_8_u16_type = @backingInt(InternPool.Index.vector_8_u16_type),
        vector_16_u16_type = @backingInt(InternPool.Index.vector_16_u16_type),
        vector_32_u16_type = @backingInt(InternPool.Index.vector_32_u16_type),
        vector_2_i32_type = @backingInt(InternPool.Index.vector_2_i32_type),
        vector_4_i32_type = @backingInt(InternPool.Index.vector_4_i32_type),
        vector_8_i32_type = @backingInt(InternPool.Index.vector_8_i32_type),
        vector_16_i32_type = @backingInt(InternPool.Index.vector_16_i32_type),
        vector_4_u32_type = @backingInt(InternPool.Index.vector_4_u32_type),
        vector_8_u32_type = @backingInt(InternPool.Index.vector_8_u32_type),
        vector_16_u32_type = @backingInt(InternPool.Index.vector_16_u32_type),
        vector_2_i64_type = @backingInt(InternPool.Index.vector_2_i64_type),
        vector_4_i64_type = @backingInt(InternPool.Index.vector_4_i64_type),
        vector_8_i64_type = @backingInt(InternPool.Index.vector_8_i64_type),
        vector_2_u64_type = @backingInt(InternPool.Index.vector_2_u64_type),
        vector_4_u64_type = @backingInt(InternPool.Index.vector_4_u64_type),
        vector_8_u64_type = @backingInt(InternPool.Index.vector_8_u64_type),
        vector_1_u128_type = @backingInt(InternPool.Index.vector_1_u128_type),
        vector_2_u128_type = @backingInt(InternPool.Index.vector_2_u128_type),
        vector_1_u256_type = @backingInt(InternPool.Index.vector_1_u256_type),
        vector_4_f16_type = @backingInt(InternPool.Index.vector_4_f16_type),
        vector_8_f16_type = @backingInt(InternPool.Index.vector_8_f16_type),
        vector_16_f16_type = @backingInt(InternPool.Index.vector_16_f16_type),
        vector_32_f16_type = @backingInt(InternPool.Index.vector_32_f16_type),
        vector_2_f32_type = @backingInt(InternPool.Index.vector_2_f32_type),
        vector_4_f32_type = @backingInt(InternPool.Index.vector_4_f32_type),
        vector_8_f32_type = @backingInt(InternPool.Index.vector_8_f32_type),
        vector_16_f32_type = @backingInt(InternPool.Index.vector_16_f32_type),
        vector_2_f64_type = @backingInt(InternPool.Index.vector_2_f64_type),
        vector_4_f64_type = @backingInt(InternPool.Index.vector_4_f64_type),
        vector_8_f64_type = @backingInt(InternPool.Index.vector_8_f64_type),
        optional_noreturn_type = @backingInt(InternPool.Index.optional_noreturn_type),
        anyerror_void_error_union_type = @backingInt(InternPool.Index.anyerror_void_error_union_type),
        adhoc_inferred_error_set_type = @backingInt(InternPool.Index.adhoc_inferred_error_set_type),
        generic_poison_type = @backingInt(InternPool.Index.generic_poison_type),
        empty_tuple_type = @backingInt(InternPool.Index.empty_tuple_type),
        undef = @backingInt(InternPool.Index.undef),
        undef_bool = @backingInt(InternPool.Index.undef_bool),
        undef_usize = @backingInt(InternPool.Index.undef_usize),
        undef_u1 = @backingInt(InternPool.Index.undef_u1),
        zero = @backingInt(InternPool.Index.zero),
        zero_usize = @backingInt(InternPool.Index.zero_usize),
        zero_u1 = @backingInt(InternPool.Index.zero_u1),
        zero_u8 = @backingInt(InternPool.Index.zero_u8),
        one = @backingInt(InternPool.Index.one),
        one_usize = @backingInt(InternPool.Index.one_usize),
        one_u1 = @backingInt(InternPool.Index.one_u1),
        one_u8 = @backingInt(InternPool.Index.one_u8),
        four_u8 = @backingInt(InternPool.Index.four_u8),
        negative_one = @backingInt(InternPool.Index.negative_one),
        void_value = @backingInt(InternPool.Index.void_value),
        unreachable_value = @backingInt(InternPool.Index.unreachable_value),
        null_value = @backingInt(InternPool.Index.null_value),
        bool_true = @backingInt(InternPool.Index.bool_true),
        bool_false = @backingInt(InternPool.Index.bool_false),
        empty_tuple = @backingInt(InternPool.Index.empty_tuple),

        /// This Ref does not correspond to any AIR instruction or constant
        /// value and may instead be used as a sentinel to indicate null.
        none = @backingInt(InternPool.Index.none),
        _,

        pub fn toInterned(ref: Ref) ?InternPool.Index {
            assert(ref != .none);
            return ref.toInternedAllowNone();
        }

        pub fn toInternedAllowNone(ref: Ref) ?InternPool.Index {
            return switch (ref) {
                .none => .none,
                else => if (@backingInt(ref) >> 31 == 0)
                    @fromBackingInt(@intCast(@as(u31, @truncate(@backingInt(ref)))))
                else
                    null,
            };
        }

        pub fn toIndex(ref: Ref) ?Index {
            assert(ref != .none);
            return ref.toIndexAllowNone();
        }

        pub fn toIndexAllowNone(ref: Ref) ?Index {
            return switch (ref) {
                .none => null,
                else => if (@backingInt(ref) >> 31 != 0)
                    @fromBackingInt(@intCast(@as(u31, @truncate(@backingInt(ref)))))
                else
                    null,
            };
        }

        pub fn toType(ref: Ref) Type {
            return .fromInterned(ref.toInterned().?);
        }

        pub fn fromIntern(ip_index: InternPool.Index) Ref {
            return switch (ip_index) {
                .none => .none,
                else => {
                    assert(@backingInt(ip_index) >> 31 == 0);
                    return @fromBackingInt(@intCast(@as(u31, @intCast(@backingInt(ip_index)))));
                },
            };
        }

        pub fn fromValue(v: Value) Ref {
            return .fromIntern(v.toIntern());
        }

        pub fn fromType(t: Type) Ref {
            return .fromIntern(t.toIntern());
        }
    };
};

pub fn add(air: *Air, arena: std.mem.Allocator, inst: Inst) !Inst.Ref {
    const index: Inst.Index = @fromBackingInt(@intCast(air.instructions.items.len));
    try air.instructions.append(arena, inst);
    return index.toRef();
}

pub fn typeOf(air: *const Air, ref: Inst.Ref) Type {
    if (ref.toIndex()) |i| return air.instructions.items[@backingInt(i)].ty;
    return Value.fromInterned(ref.toInterned().?).typeOf(&air.pool);
}
