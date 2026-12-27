const std = @import("std");
const za = @import("zarchive");

const Item = struct {
    name: []const u8,
    damage: u16,
};

const Player = struct {
    id: u64,
    name: []const u8,
    hp: f32,
    inventory: []const Item,
    guild: ?[]const u8,

    pub const schema = .{
        .version = 1,
        .fields = .{
            .id = .{ .ordinal = 0 },
            .name = .{ .ordinal = 1 },
            .hp = .{ .ordinal = 2 },
            .inventory = .{ .ordinal = 3 },
            .guild = .{ .ordinal = 4 },
        },
    };
};

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}).init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const items = [_]Item{
        .{ .name = "Iron Sword", .damage = 25 },
        .{ .name = "Fire Staff", .damage = 42 },
    };

    const player = Player{
        .id = 1001,
        .name = "DragonSlayer",
        .hp = 99.5,
        .inventory = &items,
        .guild = "ZeroCopy Guild",
    };

    var buf = try za.serializeWithHeader(Player, allocator, player);
    defer buf.deinit();

    // Zero-copy validated access directly on the byte buffer!
    const arch = try za.accessWithHeader(Player, buf.bytes());

    std.debug.print("Serialized size: {} bytes (schema hash: 0x{x})\n", .{
        buf.bytes().len,
        za.schemaHash(Player),
    });
    std.debug.print("Player #{}: {s} (hp={d:.1})\n", .{
        arch.id.get(),
        arch.name.str(),
        arch.hp.get(),
    });
    if (arch.guild.get()) |g| {
        std.debug.print("Guild: {s}\n", .{g.str()});
    }
    for (arch.inventory.slice()) |*item| {
        std.debug.print("  - {s} (dmg={})\n", .{ item.name.str(), item.damage.get() });
    }
}
