//! Shared VSR Grid block header and protocol checkpoint metadata.
//!
//! This header is used by both consensus-owned checkpoint blocks and the
//! TigerBeetle LSM blocks. LSM-specific index/value/manifest decoders stay in
//! `lsm/schema.zig`.
const std = @import("std");
const assert = std.debug.assert;
const constants = @import("../constants.zig");
const stdx = @import("stdx");
const vsr = @import("../core.zig");

pub const BlockPtr = *align(constants.sector_size) [constants.block_size]u8;
pub const BlockPtrConst = *align(constants.sector_size) const [constants.block_size]u8;

pub inline fn header_from_block(block: BlockPtrConst) *const vsr.Header.Block {
    const header = std.mem.bytesAsValue(vsr.Header.Block, block[0..@sizeOf(vsr.Header)]);
    assert(header.command == .block);
    assert(header.address > 0);
    assert(header.size >= @sizeOf(vsr.Header));
    assert(header.size > @sizeOf(vsr.Header));
    assert(header.size <= block.len);
    assert(header.block_type.valid());
    assert(header.block_type != .reserved);
    assert(header.release.value > 0);
    return header;
}

/// Copy metadata into the fixed-size block-header representation.
pub fn metadataBytes(value: anytype) [vsr.Header.Block.metadata_size]u8 {
    assert(@sizeOf(@TypeOf(value)) == vsr.Header.Block.metadata_size);
    var bytes: [vsr.Header.Block.metadata_size]u8 = undefined;
    @memcpy(&bytes, std.mem.asBytes(&value));
    return bytes;
}

/// A linked-list node used by VSR free-set and client-session checkpoints.
pub const MetadataTrailerNode = struct {
    pub const Metadata = extern struct {
        previous_trailer_block_checksum: u128,
        previous_trailer_block_checksum_padding: u128 = 0,
        previous_trailer_block_address: u64,
        reserved: [56]u8 = @splat(0),

        comptime {
            assert(stdx.no_padding(Metadata));
            assert(@sizeOf(Metadata) == vsr.Header.Block.metadata_size);
        }
    };

    pub fn metadata(block: BlockPtrConst) *const Metadata {
        const header = header_from_block(block);
        assert(header.block_type == .free_set or header.block_type == .client_sessions);
        assert(header.snapshot == 0);

        const header_metadata = std.mem.bytesAsValue(Metadata, &header.metadata_bytes);
        assert(header_metadata.previous_trailer_block_checksum_padding == 0);
        assert(stdx.zeroed(&header_metadata.reserved));
        if (header_metadata.previous_trailer_block_address == 0) {
            assert(header_metadata.previous_trailer_block_checksum == 0);
        }

        switch (header.block_type) {
            .free_set => assert((header.size - @sizeOf(vsr.Header)) % @sizeOf(u64) == 0),
            .client_sessions => assert((header.size - @sizeOf(vsr.Header)) %
                (@sizeOf(vsr.Header) + @sizeOf(u64)) == 0),
            else => unreachable,
        }
        return header_metadata;
    }

    pub fn assert_valid_header(block: BlockPtrConst) void {
        _ = metadata(block);
    }

    pub fn previous(block: BlockPtrConst) ?vsr.BlockReference {
        const header_metadata = metadata(block);
        if (header_metadata.previous_trailer_block_address == 0) {
            assert(header_metadata.previous_trailer_block_checksum == 0);
            return null;
        }
        return .{
            .checksum = header_metadata.previous_trailer_block_checksum,
            .address = header_metadata.previous_trailer_block_address,
        };
    }

    pub fn body(block: BlockPtrConst) []align(constants.cache_line_size) const u8 {
        const header = header_from_block(block);
        return block[@sizeOf(vsr.Header)..header.size];
    }
};
