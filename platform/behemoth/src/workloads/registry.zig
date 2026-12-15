const std = @import("std");
const catalog = @import("../catalog/catalog.zig");
const tuple = @import("../storage/tuple.zig");
const KV = @import("../kv/kv.zig").KV;
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const modules_name = "modules";
pub const Module = struct { name: []const u8, digest: []const u8 };

pub fn install(transaction: *catalog.Transaction) Error!void {
    errdefer transaction.rollback();
    _ = try transaction.createKV(modules_name, .{});
}

pub fn replaceLayer(transaction: *catalog.Transaction, layer: []const u8, modules: []const Module) Error!void {
    errdefer transaction.rollback();
    if (layer.len == 0) return error.InvalidName;
    var registry = try transaction.kv(modules_name);
    var arena = std.heap.ArenaAllocator.init(registry.store.allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    var update: Replacement = .{ .allocator = temp };
    for (modules) |module| {
        if (module.name.len == 0 or module.digest.len == 0) return error.InvalidValue;
        const key = try tuple.encode(temp, &.{ .{ .text = layer }, .{ .text = module.name } });
        if ((try update.new_keys.getOrPut(temp, key)).found_existing) return error.DuplicateKey;
        try update.changes.append(temp, .{ .key = key, .value = module.digest });
    }
    const prefix = try tuple.encode(temp, &.{.{ .text = layer }});
    _ = try registry.scan(.{ .keys = .{ .prefix = prefix } }, &update, Replacement.dropMissing);
    try registry.applyBatch(update.changes.items);
    try transaction.stageKV(modules_name, registry);
}

pub fn resolve(view: catalog.View, allocator: Allocator, layer: []const u8, name: []const u8) Error!?[]u8 {
    const key = try tuple.encode(allocator, &.{ .{ .text = layer }, .{ .text = name } });
    defer allocator.free(key);
    return (try view.kv(modules_name)).get(allocator, key);
}

const Replacement = struct {
    allocator: Allocator,
    new_keys: std.StringHashMapUnmanaged(void) = .empty,
    changes: std.ArrayList(KV.Change) = .empty,

    fn dropMissing(context: ?*anyopaque, _: KV.Route, key: []const u8, _: []const u8) Error!bool {
        const self: *Replacement = @ptrCast(@alignCast(context.?));
        if (!self.new_keys.contains(key)) {
            try self.changes.append(self.allocator, .{ .key = try self.allocator.dupe(u8, key), .value = null });
        }
        return true;
    }
};

test "replacement only drops missing module keys" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var replacement = Replacement{ .allocator = arena.allocator() };
    try replacement.new_keys.put(arena.allocator(), "kept", {});
    const route = KV.Route{ .partition = 0, .shard = 0 };
    _ = try Replacement.dropMissing(&replacement, route, "kept", "v");
    _ = try Replacement.dropMissing(&replacement, route, "expired", "v");
    try t.expectEqual(1, replacement.changes.items.len);
    try t.expectEqualStrings("expired", replacement.changes.items[0].key);
    try t.expect(replacement.changes.items[0].value == null);
}
