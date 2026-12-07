//! Root inside the VSR source tree so the replica simulator can import its
//! neighboring consensus and testing modules under Zig's module path rules.
comptime {
    _ = @import("consensus/replica_test.zig");
}

comptime {
    _ = @import("tigerbeetle_format_test.zig");
}
