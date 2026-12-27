const assert = @import("std").debug.assert;
const InternPool = @import("InternPool.zig");
const Type = @This();

ip_index: InternPool.Index,

pub fn fromInterned(i: InternPool.Index) Type {
    assert(i != .none);
    return .{ .ip_index = i };
}

pub fn toIntern(ty: Type) InternPool.Index {
    assert(ty.ip_index != .none);
    return ty.ip_index;
}
pub fn eql(a: Type, b: Type) bool {
    // The InternPool data structure hashes based on Key to make interned objects
    // unique. An Index can be treated simply as u32 value for the
    // purpose of Type/Value hashing and equality.
    return a.toIntern() == b.toIntern();
}

pub const u64_type: Type = .fromInterned(.u64_type);
