const std = @import("std");
const catalog = @import("../catalog/catalog.zig");
const index = @import("../catalog/index.zig");
const tuple = @import("../storage/tuple.zig");
const format = @import("../storage/format.zig");
const blocks = @import("../storage/blocks.zig");
const KV = @import("../kv/kv.zig").KV;
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;

const orders_name = "orders";
const by_tag_name = "access_tags_by_tag";
const by_order_name = "access_tags_by_order";

pub const Order = struct {
    id: []const u8,
    updated_at: u64,
    status: []const u8,
};

pub const Grant = struct { tag: []const u8, order_id: []const u8 };

pub fn install(transaction: *catalog.Transaction, options: KV.Options) Error!void {
    errdefer transaction.rollback();
    _ = try transaction.createKV(orders_name, options);
    _ = try transaction.createKV(by_tag_name, .{});
    _ = try transaction.createKV(by_order_name, .{});
}

pub fn putBatch(transaction: *catalog.Transaction, rows: []const Order) Error!void {
    errdefer transaction.rollback();
    var orders = try transaction.kv(orders_name);
    var arena = std.heap.ArenaAllocator.init(orders.store.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const writes = try temp.alloc(KV.Input, rows.len);
    for (rows, writes) |row, *write| {
        if (row.id.len == 0) return error.InvalidValue;
        const value = try temp.alloc(u8, @sizeOf(u64) + row.status.len);
        format.write(u64, value, row.updated_at);
        @memcpy(value[@sizeOf(u64)..], row.status);
        write.* = .{ .key = row.id, .value = value };
    }
    try orders.putBatch(writes);
    try transaction.stageKV(orders_name, orders);
}

pub fn grantBatch(transaction: *catalog.Transaction, grants: []const Grant) Error!void {
    return changeGrants(transaction, grants, true);
}

pub fn revokeBatch(transaction: *catalog.Transaction, grants: []const Grant) Error!void {
    return changeGrants(transaction, grants, false);
}

fn changeGrants(transaction: *catalog.Transaction, grants: []const Grant, add: bool) Error!void {
    errdefer transaction.rollback();
    var by_tag = try transaction.kv(by_tag_name);
    var by_order = try transaction.kv(by_order_name);
    var arena = std.heap.ArenaAllocator.init(by_tag.store.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const forward = try temp.alloc(KV.Change, grants.len);
    const backward = try temp.alloc(KV.Change, grants.len);
    for (grants, forward, backward) |grant, *first, *second| {
        if (grant.tag.len == 0 or grant.order_id.len == 0) return error.InvalidValue;
        first.* = .{
            .key = try index.key(temp, .non_unique, &.{.{ .text = grant.tag }}, grant.order_id),
            .value = if (add) grant.order_id else null,
        };
        second.* = .{
            .key = try index.key(temp, .non_unique, &.{.{ .text = grant.order_id }}, grant.tag),
            .value = if (add) grant.tag else null,
        };
    }
    try by_tag.applyBatch(forward);
    try by_order.applyBatch(backward);
    try transaction.stageKV(by_tag_name, by_tag);
    try transaction.stageKV(by_order_name, by_order);
}

pub const Query = struct {
    tags: []const []const u8,
    status: ?[]const u8 = null,
    offset: usize = 0,
    limit: usize = 50,
};

pub const Page = struct {
    arena: std.heap.ArenaAllocator,
    items: []const Order,
    total_count: usize,
    index_hits: usize,
    orders_probed: usize,

    pub fn deinit(self: *Page) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// The caller owns the returned status bytes. Both probes use the same snapshot.
pub fn getVisible(view: catalog.View, allocator: Allocator, id: []const u8, tag: []const u8) Error!?Order {
    const access = try view.kv(by_order_name);
    const key = try index.key(allocator, .non_unique, &.{.{ .text = id }}, tag);
    defer allocator.free(key);
    const grant = (try access.get(allocator, key)) orelse return null;
    defer allocator.free(grant);
    if (!std.mem.eql(u8, grant, tag)) return error.BadFormat;
    const orders = try view.kv(orders_name);
    const bytes = (try orders.get(allocator, id)) orelse return null;
    defer allocator.free(bytes);
    const updated = try format.read(u64, bytes);
    return .{ .id = id, .updated_at = updated, .status = try allocator.dupe(u8, bytes[8..]) };
}

pub fn listVisible(view: catalog.View, allocator: Allocator, query: Query) Error!Page {
    const window = std.math.add(usize, query.offset, query.limit) catch return error.InvalidQuery;
    const orders = try view.kv(orders_name);
    const tags = try view.kv(by_tag_name);
    var result_arena = std.heap.ArenaAllocator.init(allocator);
    errdefer result_arena.deinit();
    var working = std.heap.ArenaAllocator.init(allocator);
    defer working.deinit();
    const temp = working.allocator();

    var session = orders.store.fileSession();
    defer if (session) |*storage| storage.deinit();
    const storage = if (session) |*file| file else orders.store;
    var scan: Visibility = .{
        .orders = orders,
        .storage = storage,
        .allocator = allocator,
        .temp = temp,
        .window = if (query.limit == 0) 0 else window,
        .status = query.status,
    };
    defer {
        for (scan.best.items) |entry| allocator.free(entry.bytes);
        scan.best.deinit(allocator);
    }
    var requested: std.StringHashMapUnmanaged(void) = .empty;
    for (query.tags) |tag| {
        if ((try requested.getOrPut(temp, tag)).found_existing) continue;
        const prefix = try tuple.encode(temp, &.{.{ .text = tag }});
        _ = try tags.scan(.{ .keys = .{ .prefix = prefix } }, &scan, Visibility.visit);
    }

    std.mem.sortUnstable(Candidate, scan.best.items, {}, Candidate.before);
    const first = @min(query.offset, scan.best.items.len);
    const output = try result_arena.allocator().alloc(Order, scan.best.items.len - first);
    for (scan.best.items[first..], output) |candidate, *item| {
        item.* = .{
            .id = try result_arena.allocator().dupe(u8, candidate.id),
            .updated_at = candidate.updated_at,
            .status = try result_arena.allocator().dupe(u8, candidate.bytes[@sizeOf(u64)..]),
        };
    }
    return .{
        .arena = result_arena,
        .items = output,
        .total_count = scan.total_count,
        .index_hits = scan.index_hits,
        .orders_probed = scan.orders_probed,
    };
}

const Candidate = struct {
    id: []const u8,
    updated_at: u64,
    bytes: []u8,

    fn before(_: void, a: Candidate, b: Candidate) bool {
        return order(a, b) == .lt;
    }

    fn order(a: Candidate, b: Candidate) std.math.Order {
        if (a.updated_at != b.updated_at) return std.math.order(b.updated_at, a.updated_at);
        return std.mem.order(u8, a.id, b.id);
    }

    fn worstFirst(_: void, a: Candidate, b: Candidate) std.math.Order {
        return order(b, a);
    }
};

const Visibility = struct {
    orders: KV,
    storage: *blocks.Store,
    allocator: Allocator,
    temp: Allocator,
    window: usize,
    status: ?[]const u8,
    seen: std.StringHashMapUnmanaged(void) = .empty,
    best: std.PriorityQueue(Candidate, void, Candidate.worstFirst) = .empty,
    total_count: usize = 0,
    index_hits: usize = 0,
    orders_probed: usize = 0,

    fn visit(context: ?*anyopaque, _: KV.Route, _: []const u8, id: []const u8) Error!bool {
        const self: *Visibility = @ptrCast(@alignCast(context.?));
        self.index_hits += 1;
        const seen = try self.seen.getOrPut(self.temp, id);
        if (seen.found_existing) return true;
        seen.key_ptr.* = try self.temp.dupe(u8, id);
        self.orders_probed += 1;
        const bytes = (try self.orders.getWithStore(self.storage, self.allocator, id)) orelse return true;
        var retained = false;
        defer if (!retained) self.allocator.free(bytes);
        const updated_at = try format.read(u64, bytes);
        if (self.status) |status| {
            if (!std.mem.eql(u8, bytes[@sizeOf(u64)..], status)) return true;
        }
        self.total_count += 1;
        if (self.window == 0) return true;
        const candidate: Candidate = .{ .id = seen.key_ptr.*, .updated_at = updated_at, .bytes = bytes };
        if (self.best.count() == self.window) {
            if (Candidate.order(candidate, self.best.peek().?) != .lt) return true;
            self.allocator.free(self.best.pop().?.bytes);
        }
        try self.best.push(self.allocator, candidate);
        retained = true;
        return true;
    }
};

test "order candidates break equal timestamps by stable id" {
    const a = Candidate{ .id = "a", .updated_at = 10, .bytes = &.{} };
    var b = Candidate{ .id = "b", .updated_at = 10, .bytes = &.{} };
    try std.testing.expect(Candidate.before({}, a, b));
    b.updated_at = 11;
    try std.testing.expect(Candidate.before({}, b, a));
}
