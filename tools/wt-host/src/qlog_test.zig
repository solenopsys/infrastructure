const std = @import("std");
const sys = @import("wt-platform");
const QlogWriter = @import("wt-core").quic_qlog.QlogWriter;

test "a trace never opens a file that is already there" {
    // Named after the ODCID the client chose: another client picking the
    // same one truncated its trace, and a symlink planted there was followed.
    var dir_buf: [64]u8 = undefined;
    var rnd: [4]u8 = undefined;
    sys.randomBytes(&rnd);
    const dir = try std.fmt.bufPrint(&dir_buf, "/tmp/quic-zig-qlog-{x}", .{rnd});
    try sys.makeDir(dir);
    const odcid = [_]u8{ 0xab, 0xcd };
    var path_buf: [96]u8 = undefined;
    const path = try std.fmt.bufPrint(&path_buf, "{s}/abcd_server.sqlog", .{dir});
    const existing = try sys.createFile(path);
    try existing.writeAll("keep");
    existing.close();

    try std.testing.expect(QlogWriter.init(dir, &odcid, true) == null);
    const kept = try sys.readFileAlloc(std.testing.allocator, path, 64);
    defer std.testing.allocator.free(kept);
    try std.testing.expectEqualStrings("keep", kept);

    path_buf[path.len] = 0;
    _ = std.c.unlink(path_buf[0..path.len :0]);
    dir_buf[dir.len] = 0;
    _ = std.c.rmdir(dir_buf[0..dir.len :0]);
}
