const std = @import("std");
const db = @import("behemoth");
const buddy = @import("buddy");
const adapter = @import("behemoth_buddy");
const benchmark = @import("kv.zig");

extern "c" fn mkstemp([*:0]u8) c_int;
extern "c" fn close(c_int) c_int;
extern "c" fn unlink([*:0]const u8) c_int;

pub fn main(init: std.process.Init) !void {
    var path = "/tmp/behemoth-kv-bench-XXXXXX".* ++ [_:0]u8{0};
    const fd = mkstemp(&path);
    if (fd < 0) return error.TempFile;
    _ = close(fd);
    defer _ = unlink(&path);
    var file = try buddy.Store.openFile(init.gpa, &path, 256);
    defer file.deinit();
    var store = db.Store.initBacked(init.gpa, adapter.backing(&file));
    defer store.deinit();
    try benchmark.exercise(&store, init.io, "Buddy file");
}
