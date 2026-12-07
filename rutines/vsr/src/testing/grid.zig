//! Test-only validation of TigerBeetle LSM table blocks in simulated storage.
const assert = @import("std").debug.assert;
const grid_block = @import("../consensus/grid_block.zig");
const schema = @import("../lsm/schema.zig");
const TestStorage = @import("storage.zig").Storage;

/// Verify that simulated storage contains an index block and every referenced
/// value block. Production storage deliberately skips this test-only check.
pub fn verify_table(grid: anytype, index_address: u64, index_checksum: u128) void {
    const Grid = @TypeOf(grid.*);
    if (comptime Grid.StorageType != TestStorage) return;
    assert(index_address > 0);

    const index_block = blk: {
        if (grid.read_block_from_write_queues_for_testing(index_address, index_checksum)) |block| {
            break :blk block;
        } else {
            break :blk grid.superblock.storage.grid_block(index_address).?;
        }
    };
    const index_schema = schema.TableIndex.from_block_without_schema(index_block);
    const index_block_header = grid_block.header_from_block(index_block);

    assert(index_block_header.address == index_address);
    assert(index_block_header.checksum == index_checksum);
    assert(index_block_header.block_type == .storage_index);

    for (
        index_schema.value_addresses_used(index_block),
        index_schema.value_checksums_used(index_block),
    ) |value_address, value_checksum| {
        const value_block = blk: {
            if (grid.read_block_from_write_queues_for_testing(
                value_address,
                value_checksum.value,
            )) |block| {
                break :blk block;
            } else {
                break :blk grid.superblock.storage.grid_block(value_address).?;
            }
        };
        const value_block_header = grid_block.header_from_block(value_block);

        assert(value_block_header.address == value_address);
        assert(value_block_header.checksum == value_checksum.value);
        assert(value_block_header.block_type == .storage_value);
    }
}
