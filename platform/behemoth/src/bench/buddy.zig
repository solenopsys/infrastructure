const std = @import("std");
const db = @import("behemoth");
const buddy = @import("buddy");
const adapter = @import("behemoth_buddy");
const benchmark = @import("table.zig");
const records = @import("records.zig");

extern "c" fn mkstemp([*:0]u8) c_int;
extern "c" fn close(c_int) c_int;
extern "c" fn unlink([*:0]const u8) c_int;

pub fn main(init: std.process.Init) !void {
    var args = std.process.Args.Iterator.init(init.minimal.args);
    _ = args.next();
    const indexed = if (args.next()) |arg| std.mem.eql(u8, arg, "records") else false;
    for ([_]db.Table.Layout{ .row, .column }) |layout| try run(init, layout, indexed);
}

fn run(init: std.process.Init, layout: db.Table.Layout, indexed: bool) !void {
    const template = if (indexed) ".zig-cache/behemoth-records-XXXXXX" else "/tmp/behemoth-bench-XXXXXX";
    const path = try init.gpa.dupeSentinel(u8, template, 0);
    defer init.gpa.free(path);
    const fd = mkstemp(path.ptr);
    if (fd < 0) return error.TempFile;
    _ = close(fd);
    defer _ = unlink(path.ptr);
    var file = try buddy.Store.openFile(init.gpa, path.ptr, 256);
    defer file.deinit();
    var store = db.Store.initBacked(init.gpa, adapter.backing(&file));
    defer store.deinit();
    if (indexed) {
        try records.exercise(&store, init.io, layout, "Buddy file");
    } else {
        try benchmark.exercise(&store, init.io, layout, "Buddy file");
    }
}
