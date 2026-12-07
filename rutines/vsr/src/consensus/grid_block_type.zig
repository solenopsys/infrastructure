//! Block kinds carried by the VSR Grid header and repair protocol.
//! Values 3–5 are backend-owned payload classes; their numeric assignments
//! preserve the existing TigerBeetle wire/disk representation.
const std = @import("std");

pub const GridBlockType = enum(u8) {
    reserved = 0,
    free_set = 1,
    client_sessions = 2,
    storage_metadata = 3,
    storage_index = 4,
    storage_value = 5,

    pub fn valid(block_type: GridBlockType) bool {
        _ = std.enums.fromInt(GridBlockType, @backingInt(block_type)) orelse return false;
        return true;
    }
};

test "Grid block type keeps persisted TigerBeetle discriminants" {
    try std.testing.expectEqual(@as(u8, 0), @backingInt(GridBlockType.reserved));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(GridBlockType.free_set));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(GridBlockType.client_sessions));
    try std.testing.expectEqual(@as(u8, 3), @backingInt(GridBlockType.storage_metadata));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(GridBlockType.storage_index));
    try std.testing.expectEqual(@as(u8, 5), @backingInt(GridBlockType.storage_value));
    try std.testing.expect(GridBlockType.storage_value.valid());
}
