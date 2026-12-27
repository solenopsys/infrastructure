//! QEMU fault harness. Only the sector image survives a reset.
const std = @import("std");
const db = @import("behemoth");
const Volume = @import("behemoth-revolution").Volume;
pub const panic = std.debug.FullPanic(fail);
fn fail(msg: []const u8, _: ?usize) noreturn {
    print("FAIL ");
    stop(msg);
}
fn print(msg: []const u8) void {
    const uart: *volatile u32 = @ptrFromInt(0x09000000);
    for (msg) |c| uart.* = c;
}
fn receive(bytes: []u8) void {
    const flags: *volatile u32 = @ptrFromInt(0x09000018);
    const uart: *volatile u32 = @ptrFromInt(0x09000000);
    for (bytes) |*byte| {
        while (flags.* & 16 != 0) asm volatile ("yield");
        byte.* = @truncate(uart.*);
    }
}
fn stop(msg: []const u8) noreturn {
    print(msg);
    print("\n");
    while (true) asm volatile ("wfi");
}
const control: *volatile u8 = @ptrFromInt(0x47000000);
const disk: *[4 * 1024 * 1024]u8 = @ptrFromInt(0x47100000);
var pending: [disk.len]u8 = undefined;
var memory: [32 * 1024 * 1024]u8 = undefined;
var active = false;
var published = false;
fn read(_: *anyopaque, at: u64, data: []u8) !void {
    @memcpy(data, pending[at..][0..data.len]);
}
fn write(_: *anyopaque, at: u64, data: []const u8) !void {
    if (active and at < 8192) {
        if (control.* == 2) {
            @memcpy(disk[at..][0..32], data[0..32]);
            stop("TORN");
        }
        published = true;
    }
    @memcpy(pending[at..][0..data.len], data);
}
fn flush(_: *anyopaque) !void {
    if (active and control.* == 1) stop("BEFORE");
    @memcpy(disk, &pending);
    if (published and control.* == 3) stop("AFTER");
}

const scope = db.Scope{ .tenant = "a", .module = "orders", .store = "test" };
fn apply(cat: *db.Catalog) !void {
    if (try db.executeOnce(cat, scope, "operations", "op-42", "one", insert) != 42) return error.BadReceipt;
}
fn insert(tx: *db.CatalogTransaction, id: []const u8) db.Error!u64 {
    try db.Orders.putBatch(tx, &.{.{ .id = id, .updated_at = 42, .status = "open" }});
    try db.Orders.grantBatch(tx, &.{.{ .tag = "team", .order_id = id }});
    return 42;
}
fn verify(cat: db.Catalog, expected: usize) !void {
    const view = try cat.view(scope);
    var result = try db.Orders.listVisible(view, cat.store.allocator, .{ .tags = &.{"team"} });
    defer result.deinit();
    if (result.total_count != expected or result.index_hits != expected) return error.IndexMismatch;
    if (expected != 0 and result.items[0].updated_at != 42) return error.BadOrder;
}
fn run() !void {
    var heap = std.heap.FixedBufferAllocator.init(&memory);
    const a = heap.allocator();
    if (control.* >= 6) {
        const fragment = @import("fragment");
        var source = db.Store.init(a);
        if (control.* == 6 or control.* == 9) {
            var plan = try fragment.sample(&source);
            _ = try plan.select(&.{&source}, &.{true});
            try plan.send(&source, disk[0..fragment.packet]);
            print("SEND\n");
            print(disk[0..if (control.* == 6) @as(usize, fragment.packet) else fragment.header]);
            receive(disk[0..fragment.reply_size]);
            var total: fragment.Total = .{};
            if (!try plan.merge(disk[0..fragment.reply_size], &total) or total.sum != 246 or total.count != 4) return error.BadReply;
        } else {
            const request = disk[0..if (control.* == 10) @as(usize, fragment.header) else fragment.packet];
            if (control.* == 10) _ = try fragment.sample(&source);
            print("READY\n");
            receive(request);
            var worker = try fragment.Worker.open(&source, request);
            var runtime: @import("rutineset").Runtime = undefined;
            try worker.start(&runtime);
            try runtime.tick();
            if (control.* == 7) stop("INTERRUPTED");
            while (!worker.done) try runtime.tick();
            print(&try worker.reply());
        }
        return;
    }
    @memcpy(&pending, disk);
    var volume = Volume{ .allocator = a, .device = .{ .context = &pending, .read = read, .write = write, .flush = flush }, .size = disk.len, .base = 0 };
    try volume.recover();
    var store = db.Store.initBacked(a, volume.backing());
    if (control.* == 0) {
        var cat = try db.Catalog.create(&store, volume.catalogHead());
        var tx = try cat.begin(scope);
        defer tx.deinit();
        try db.Orders.install(&tx, .{});
        _ = try tx.createKV("operations", .{});
        _ = try tx.commit();
        return;
    }
    var cat = try db.Catalog.open(&store, volume.catalogHead());
    if (control.* <= 3) {
        active = true;
        try apply(&cat);
        return error.MissedFault;
    }
    try verify(cat, if (control.* == 5) 1 else 0);
    try apply(&cat);
    const root = cat.snapshot;
    try apply(&cat);
    if (!std.mem.eql(u8, &root, &cat.snapshot)) return error.ReplayedTwice;
    try verify(cat, 1);
}
export fn guest() noreturn {
    run() catch |e| fail(@errorName(e), null);
    stop("PASS");
}
