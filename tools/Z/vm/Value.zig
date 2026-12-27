const assert = @import("std").debug.assert;
const InternPool = @import("InternPool.zig");
const Value = @This();

ip_index: InternPool.Index,

pub fn fromInterned(i: InternPool.Index) Value {
    assert(i != .none);
    return .{ .ip_index = i };
}

pub fn toIntern(val: Value) InternPool.Index {
    assert(val.ip_index != .none);
    return val.ip_index;
}

pub fn typeOf(val: Value, ip: *const InternPool) @import("Type.zig") {
    return .fromInterned(ip.get(val.toIntern()).ty);
}
