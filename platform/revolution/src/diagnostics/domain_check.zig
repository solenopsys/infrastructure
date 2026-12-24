const std = @import("std");
const d = @import("rutineset").domains;
const hal = @import("hal");
var tree: d.Tree = undefined;
var active: std.atomic.Value(bool) = .init(false);
var a: d.Id = undefined;
var b: d.Id = undefined;
var p: d.Id = undefined;

pub fn pending() bool {
    return active.load(.acquire) and tree.hasWork(b);
}

pub fn serve() void {
    if (!pending()) return;
    _ = tree.pump(b);
    while (tree.receive(b)) |c| {
        tree.send(b, .{ .target = c.source, .request = c.request, .operation = 2, .payload = c.payload }) catch @panic("domain reply");
        _ = tree.pump(b);
        hal.sendWakeIpi(0);
    }
}
pub fn check() !void {
    tree = try d.Tree.init(.{ .cpus = 15, .first_page = 0, .pages = 64, .rights = d.Grant.all, .delegate = d.Grant.all });
    p = try tree.create(d.root, .{ .cpus = 7, .first_page = 0, .pages = 32, .rights = d.Grant.spawn | d.Grant.route });
    a = try tree.create(p, .{ .cpus = 1, .first_page = 0, .pages = 8 });
    b = try tree.create(p, .{ .cpus = 2, .first_page = 8, .pages = 8 });
    try tree.bind(p, a, b, 1);
    try tree.bind(p, b, a, 2);
    active.store(true, .release);
    defer active.store(false, .release);
    for (0..256) |seq| {
        try tree.send(a, .{ .target = b, .operation = 1, .request = @intCast(seq) });
        if (tree.pump(a) != 1 or tree.pump(p) != 1) return error.Route;
        hal.sendWakeIpi(1);
        while (!tree.hasWork(p)) hal.cpuRelax();
        if (tree.pump(p) != 1 or tree.pump(a) != 1) return error.ReturnRoute;
        const c = tree.receive(a) orelse return error.NoReply;
        if (c.request != seq or c.source != b or c.operation != 2) return error.BadReply;
    }
}
