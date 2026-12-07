//! Physical data-file regions used by the TigerBeetle adapter.
//! Consensus and alternate storage backends use `StorageRegion` instead.
const std = @import("std");
const assert = std.debug.assert;

const vsr = @import("vsr");
const constants = vsr.constants;

pub const Zone = enum {
    superblock,
    wal_headers,
    wal_prepares,
    client_replies,
    /// Physical alignment gap between the client-replies area and Grid.
    grid_padding,
    grid,

    const size_superblock = vsr.superblock.superblock_zone_size;
    const size_wal_headers = constants.journal_size_headers;
    const size_wal_prepares = constants.journal_size_prepares;
    const size_client_replies = constants.client_replies_size;
    const size_grid_padding = size_grid_padding: {
        const grid_start_unaligned = size_superblock +
            size_wal_headers +
            size_wal_prepares +
            size_client_replies;
        const grid_start_aligned = std.mem.alignForward(
            usize,
            grid_start_unaligned,
            constants.block_size,
        );
        break :size_grid_padding grid_start_aligned - grid_start_unaligned;
    };

    comptime {
        for (.{
            size_superblock,
            size_wal_headers,
            size_wal_prepares,
            size_client_replies,
            size_grid_padding,
        }) |zone_size| assert(zone_size % constants.sector_size == 0);

        for (std.enums.values(Zone)) |zone| {
            assert(Zone.start(zone) % constants.sector_size == 0);
        }
        assert(Zone.start(.grid) % constants.block_size == 0);
    }

    pub fn offset(zone: Zone, offset_logical: u64) u64 {
        if (zone.size()) |zone_size| assert(offset_logical < zone_size);
        return zone.start() + offset_logical;
    }

    pub fn start(zone: Zone) u64 {
        comptime var start_offset = 0;
        inline for (comptime std.enums.values(Zone)) |item| {
            if (item == zone) return start_offset;
            start_offset += comptime size(item) orelse 0;
        }
        unreachable;
    }

    pub fn size(zone: Zone) ?u64 {
        return switch (zone) {
            .superblock => size_superblock,
            .wal_headers => size_wal_headers,
            .wal_prepares => size_wal_prepares,
            .client_replies => size_client_replies,
            .grid_padding => size_grid_padding,
            .grid => null,
        };
    }

    pub fn dsync(zone: Zone) bool {
        return switch (zone) {
            .grid => false,
            else => true,
        };
    }

    comptime {
        for (std.enums.values(Zone)) |zone| {
            if (!zone.dsync()) assert(zone == .grid);
        }
    }

    pub fn verify_iop(zone: Zone, buffer: []const u8, offset_in_zone: u64) void {
        if (zone.size()) |zone_size| assert(offset_in_zone + buffer.len <= zone_size);
        assert(@intFromPtr(buffer.ptr) % constants.sector_size == 0);
        assert(buffer.len % constants.sector_size == 0);
        assert(buffer.len > 0);
        const offset_in_storage = zone.offset(offset_in_zone);
        assert(offset_in_storage % constants.sector_size == 0);
        if (zone == .grid) assert(offset_in_storage % constants.block_size == 0);
    }

    pub fn from_region(region: vsr.StorageRegion) Zone {
        return switch (region) {
            .superblock => .superblock,
            .wal_headers => .wal_headers,
            .wal_prepares => .wal_prepares,
            .client_replies => .client_replies,
            .grid => .grid,
        };
    }

    pub fn to_region(zone: Zone) ?vsr.StorageRegion {
        return switch (zone) {
            .superblock => .superblock,
            .wal_headers => .wal_headers,
            .wal_prepares => .wal_prepares,
            .client_replies => .client_replies,
            .grid_padding => null,
            .grid => .grid,
        };
    }
};

/// Minimum size of TigerBeetle's contiguous file, including its Grid alignment gap.
pub const file_storage_size_min = vsr.superblock.protocol_storage_size_min +
    Zone.size(.grid_padding).?;

comptime {
    assert(Zone.from_region(.grid) == .grid);
    assert(Zone.to_region(.grid_padding) == null);
}
