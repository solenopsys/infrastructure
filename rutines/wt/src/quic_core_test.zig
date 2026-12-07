comptime {
    _ = @import("wt-test-platform");
}

test {
    _ = @import("quic/lossy_link_test.zig");
}
