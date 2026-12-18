export fn rev_sha256(buf: [*]const u8, len: usize, out: *[32]u8) void {
    @import("std").crypto.hash.sha2.Sha256.hash(buf[0..len], out, .{});
}
