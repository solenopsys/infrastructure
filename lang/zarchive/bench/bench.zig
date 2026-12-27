const std = @import("std");
const za = @import("zarchive");

const Item = struct {
    id: u32,
    name: []const u8,
    damage: u16,
    weight: f32,
};

const Player = struct {
    id: u64,
    name: []const u8,
    x: f64,
    y: f64,
    z: f64,
    hp: f32,
    active: bool,
    scores: []const u32,
    inventory: []const Item,
};

const WorldSnapshot = struct {
    tick: u64,
    name: []const u8,
    players: []const Player,
};

fn nowNs() u64 {
    var ts: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

fn buildWorld(allocator: std.mem.Allocator, num_players: usize) !WorldSnapshot {
    const players = try allocator.alloc(Player, num_players);
    for (0..num_players) |i| {
        const inventory = try allocator.alloc(Item, 4);
        for (0..4) |j| {
            inventory[j] = .{
                .id = @intCast(i * 4 + j),
                .name = try std.fmt.allocPrint(allocator, "Item_{}_{}", .{ i, j }),
                .damage = @intCast((i + j * 7) % 500),
                .weight = 1.5 + @as(f32, @floatFromInt(j)) * 0.75,
            };
        }
        const scores = try allocator.alloc(u32, 8);
        for (0..8) |k| {
            scores[k] = @intCast((i * 13 + k * 17) % 10000);
        }
        players[i] = .{
            .id = @as(u64, @intCast(i)) + 1,
            .name = try std.fmt.allocPrint(allocator, "Player_{d:0>4}", .{i}),
            .x = @as(f64, @floatFromInt(i)) * 1.25,
            .y = @as(f64, @floatFromInt(i)) * -0.5,
            .z = 10.0 + @as(f64, @floatFromInt(i)) * 0.1,
            .hp = 100.0 - @as(f32, @floatFromInt(i % 50)),
            .active = (i % 3) != 0,
            .scores = scores,
            .inventory = inventory,
        };
    }
    return .{
        .tick = 987_654_321,
        .name = "world-alpha-01",
        .players = players,
    };
}

fn sumArchived(w: *const za.Archived(WorldSnapshot)) u64 {
    var acc: u64 = w.tick.get() + w.name.lenNative();
    for (w.players.slice()) |*p| {
        acc +%= p.id.get();
        acc +%= p.name.lenNative();
        acc +%= if (p.active.get()) 1 else 0;
        acc +%= @as(u64, @intFromFloat(p.hp.get()));
        for (p.scores.slice()) |s| {
            acc +%= s.get();
        }
        for (p.inventory.slice()) |*it| {
            acc +%= it.id.get();
            acc +%= it.damage.get();
            acc +%= it.name.lenNative();
        }
    }
    return acc;
}

fn sumNative(w: WorldSnapshot) u64 {
    var acc: u64 = w.tick + w.name.len;
    for (w.players) |p| {
        acc +%= p.id;
        acc +%= p.name.len;
        acc +%= if (p.active) 1 else 0;
        acc +%= @as(u64, @intFromFloat(p.hp));
        for (p.scores) |s| {
            acc +%= s;
        }
        for (p.inventory) |it| {
            acc +%= it.id;
            acc +%= it.damage;
            acc +%= it.name.len;
        }
    }
    return acc;
}

pub fn main() !void {
    const allocator = std.heap.smp_allocator;
    var setup_arena = std.heap.ArenaAllocator.init(allocator);
    defer setup_arena.deinit();

    const num_players: usize = 1000;
    const world = try buildWorld(setup_arena.allocator(), num_players);
    const expected_sum = sumNative(world);

    var buf = try za.serialize(WorldSnapshot, allocator, world);
    defer buf.deinit();
    const slice: []const u8 = buf.bytes();

    // Verify correctness
    {
        const arch = try za.access(WorldSnapshot, slice);
        const got = sumArchived(arch);
        if (got != expected_sum) {
            std.debug.print("CHECKSUM MISMATCH: expected {}, got {}\n", .{ expected_sum, got });
            return error.ChecksumMismatch;
        }
    }

    std.debug.print("=== Zig zarchive benchmark (N={} players) ===\n", .{num_players});
    std.debug.print("Serialized buffer size: {} bytes\n", .{slice.len});
    std.debug.print("Checksum: {}\n", .{expected_sum});

    // 1. Serialize
    {
        const iters: u64 = 500;
        for (0..20) |_| {
            var b = try za.serialize(WorldSnapshot, allocator, world);
            std.mem.doNotOptimizeAway(b.bytes().ptr);
            b.deinit();
        }
        const t0 = nowNs();
        for (0..iters) |_| {
            var b = try za.serialize(WorldSnapshot, allocator, world);
            std.mem.doNotOptimizeAway(b.bytes().ptr);
            b.deinit();
        }
        const elapsed_ns = nowNs() - t0;
        const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters));
        const mb_per_s = (@as(f64, @floatFromInt(slice.len * iters))) / (@as(f64, @floatFromInt(elapsed_ns)) * 1e-3);
        std.debug.print("1. serialize (fresh alloc):    {d:>10.1} ns/op  ({d:.2} MB/s)\n", .{ ns_per_op, mb_per_s });
    }

    // 1b. Serialize into reused buffer (zero mmap/alloc overhead)
    {
        const iters: u64 = 2000;
        var reusable = try za.AlignedBuffer.initCapacity(allocator, slice.len);
        defer reusable.deinit();
        for (0..50) |_| {
            const out = try za.serializeInto(WorldSnapshot, &reusable, world);
            std.mem.doNotOptimizeAway(out.ptr);
        }
        const t0 = nowNs();
        for (0..iters) |_| {
            const out = try za.serializeInto(WorldSnapshot, &reusable, world);
            std.mem.doNotOptimizeAway(out.ptr);
        }
        const elapsed_ns = nowNs() - t0;
        const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters));
        const mb_per_s = (@as(f64, @floatFromInt(slice.len * iters))) / (@as(f64, @floatFromInt(elapsed_ns)) * 1e-3);
        std.debug.print("1b. serialize (reused buf):    {d:>10.1} ns/op  ({d:.2} MB/s)\n", .{ ns_per_op, mb_per_s });
    }

    // 2. Zero-copy accessUnchecked + O(1) random field read
    {
        const iters: u64 = 10_000_000;
        var sink: u64 = 0;
        var slice_var = slice;
        const t0 = nowNs();
        for (0..iters) |i| {
            std.mem.doNotOptimizeAway(&slice_var);
            const arch = za.accessUnchecked(WorldSnapshot, slice_var);
            const idx = i & 511;
            const p = arch.players.at(idx);
            sink +%= arch.tick.get();
            sink +%= p.inventory.at(2).damage.get();
            sink +%= p.name.lenNative();
        }
        const elapsed_ns = nowNs() - t0;
        std.mem.doNotOptimizeAway(sink);
        const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters));
        std.debug.print("2. zero-copy unchecked O(1):   {d:>10.2} ns/op\n", .{ns_per_op});
    }

    // 3. Zero-copy accessUnchecked + full scan of all 1000 players
    {
        const iters: u64 = 20_000;
        var sink: u64 = 0;
        var slice_var = slice;
        const t0 = nowNs();
        for (0..iters) |_| {
            std.mem.doNotOptimizeAway(&slice_var);
            const arch = za.accessUnchecked(WorldSnapshot, slice_var);
            sink +%= sumArchived(arch);
        }
        const elapsed_ns = nowNs() - t0;
        std.mem.doNotOptimizeAway(sink);
        const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters));
        const gb_per_s = (@as(f64, @floatFromInt(slice.len * iters))) / @as(f64, @floatFromInt(elapsed_ns));
        std.debug.print("3. zero-copy unchecked scan:   {d:>10.1} ns/op  ({d:.2} GB/s)\n", .{ ns_per_op, gb_per_s });
    }

    // 4. Validated access (full check) + O(1) read
    {
        const iters: u64 = 5_000;
        var sink: u64 = 0;
        var slice_var = slice;
        const t0 = nowNs();
        for (0..iters) |_| {
            std.mem.doNotOptimizeAway(&slice_var);
            const arch = try za.access(WorldSnapshot, slice_var);
            sink +%= arch.players.at(500).inventory.at(2).damage.get();
        }
        const elapsed_ns = nowNs() - t0;
        std.mem.doNotOptimizeAway(sink);
        const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters));
        const gb_per_s = (@as(f64, @floatFromInt(slice.len * iters))) / @as(f64, @floatFromInt(elapsed_ns));
        std.debug.print("4. validated access (check):   {d:>10.1} ns/op  ({d:.2} GB/s)\n", .{ ns_per_op, gb_per_s });
    }

    // 5. Full deserialize (allocating native WorldSnapshot into Arena)
    {
        const iters: u64 = 500;
        var sink: u64 = 0;
        var slice_var = slice;
        const t0 = nowNs();
        for (0..iters) |_| {
            var arena = std.heap.ArenaAllocator.init(allocator);
            defer arena.deinit();
            std.mem.doNotOptimizeAway(&slice_var);
            const arch = za.accessUnchecked(WorldSnapshot, slice_var);
            const native = try za.deserialize(WorldSnapshot, arena.allocator(), arch);
            sink +%= native.players[500].inventory[2].damage;
        }
        const elapsed_ns = nowNs() - t0;
        std.mem.doNotOptimizeAway(sink);
        const ns_per_op = @as(f64, @floatFromInt(elapsed_ns)) / @as(f64, @floatFromInt(iters));
        std.debug.print("5. full deserialize (arena):   {d:>10.1} ns/op\n", .{ns_per_op});
    }

    // 6. Containers benchmark: HashMap & OrderedMap (1000 string->u64 entries)
    {
        const StrMap = za.HashMap(za.String, u64);
        const OrdMap = za.OrderedMap(u32, za.String);

        var hm_items = try setup_arena.allocator().alloc(StrMap.KV, num_players);
        var om_items = try setup_arena.allocator().alloc(OrdMap.KV, num_players);
        for (0..num_players) |i| {
            hm_items[i] = .{
                .key = za.String.from(world.players[i].name),
                .value = world.players[i].id,
            };
            om_items[i] = .{
                .key = @intCast((i * 7919) % 100000),
                .value = za.String.from(world.players[i].name),
            };
        }

        var hm_buf = try za.serialize(StrMap, allocator, StrMap.fromSlice(hm_items));
        defer hm_buf.deinit();
        var om_buf = try za.serialize(OrdMap, allocator, OrdMap.fromSlice(om_items));
        defer om_buf.deinit();

        const arch_hm = try za.access(StrMap, hm_buf.bytes());
        const arch_om = try za.access(OrdMap, om_buf.bytes());

        const iters: u64 = 2_000_000;
        var sink: u64 = 0;
        const t0 = nowNs();
        for (0..iters) |i| {
            const k = world.players[i & 511].name;
            if (arch_hm.get(k)) |v| sink +%= v.get();
        }
        const hm_ns = nowNs() - t0;

        const t1 = nowNs();
        for (0..iters) |i| {
            const k = om_items[i & 511].key;
            if (arch_om.get(k)) |v| sink +%= v.len();
        }
        const om_ns = nowNs() - t1;
        std.mem.doNotOptimizeAway(sink);

        std.debug.print("6a. HashMap(String,u64).get:   {d:>10.2} ns/op  ({} bytes)\n", .{
            @as(f64, @floatFromInt(hm_ns)) / @as(f64, @floatFromInt(iters)),
            hm_buf.bytes().len,
        });
        std.debug.print("6b. OrderedMap(u32,Str).get:   {d:>10.2} ns/op  ({} bytes)\n", .{
            @as(f64, @floatFromInt(om_ns)) / @as(f64, @floatFromInt(iters)),
            om_buf.bytes().len,
        });
    }
}
