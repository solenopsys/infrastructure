//! TigerBeetle-specific checks for its persistent layout on top of the generic VSR formatter.
const std = @import("std");
const vsr = @import("vsr");
const tb = @import("vsr-tigerbeetle");
const Storage = tb.testing_storage.Storage;
const constants = vsr.constants;
const Header = vsr.Header;
const superblock_copy_size = vsr.superblock.superblock_copy_size;
const writes_max = vsr.replica_format.writes_max;

test "TigerBeetle format persists the expected legacy layout" {
    const allocator = std.testing.allocator;
    const cluster = 0;
    const replica = 1;
    const replica_count = 1;

    var storage = try Storage.init(allocator, .{
        .size = Storage.storage_size_min,
        .iops_write_max = writes_max,
    });
    defer storage.deinit(allocator);

    var prng = vsr.stdx.PRNG.from_seed_testing();
    prng.fill(storage.memory);

    try vsr.format(Storage, allocator, &storage, .{
        .cluster = cluster,
        .release = vsr.Release.minimum,
        .replica = replica,
        .replica_count = replica_count,
        .view = null,
    });

    var copy: u8 = 0;
    while (copy < constants.superblock_copies) : (copy += 1) {
        const header = storage.superblock_header(copy);
        try std.testing.expectEqual(header.copy, copy);
        try std.testing.expectEqual(header.cluster, cluster);
        try std.testing.expectEqual(header.sequence, 1);
        try std.testing.expectEqual(header.vsr_state.checkpoint.storage_size, storage.size);
        try std.testing.expectEqual(header.vsr_state.checkpoint.header.op, 0);
        try std.testing.expectEqual(header.vsr_state.commit_max, 0);
        try std.testing.expectEqual(header.vsr_state.view, 0);
        try std.testing.expectEqual(header.vsr_state.log_view, 0);
        try std.testing.expectEqual(header.vsr_state.replica_id, header.vsr_state.members[replica]);
        try std.testing.expectEqual(header.vsr_state.replica_count, replica_count);
    }

    for (storage.wal_headers(), storage.wal_prepares(), 0..) |header, *message, slot| {
        try std.testing.expect(std.meta.eql(header, message.header));
        try std.testing.expect(header.valid_checksum());
        try std.testing.expect(header.valid_checksum_body(&[0]u8{}));
        try std.testing.expectEqual(header.invalid(), null);
        try std.testing.expectEqual(header.cluster, cluster);
        try std.testing.expectEqual(header.op, slot);
        try std.testing.expectEqual(header.size, @sizeOf(Header));
        try std.testing.expectEqual(header.command, .prepare);
        if (slot == 0) {
            try std.testing.expectEqual(header.operation, .root);
        } else {
            try std.testing.expectEqual(header.operation, .reserved);
        }
    }

    try std.testing.expectEqual(storage.client_replies().len, constants.clients_max);
    try std.testing.expectEqual(tb.Zone.grid.start() % constants.sector_size, 0);

    // Normalize untouched bytes so the checksum checks the persisted format, not allocator data.
    for (0..constants.superblock_copies) |i| {
        const start = tb.Zone.superblock.offset(i * superblock_copy_size) +
            @sizeOf(vsr.superblock.SuperBlockHeader);
        @memset(storage.memory[start..][0 .. superblock_copy_size - @sizeOf(vsr.superblock.SuperBlockHeader)], 0xaa);
    }
    for (0..constants.journal_slot_count) |slot| {
        const start = tb.Zone.wal_prepares.offset(slot * constants.message_size_max) +
            vsr.sector_ceil(@sizeOf(Header.Prepare));
        @memset(storage.memory[start..][0 .. constants.message_size_max - vsr.sector_ceil(@sizeOf(Header.Prepare))], 0xaa);
    }
    @memset(
        storage.memory[tb.Zone.client_replies.offset(0)..][0..tb.Zone.client_replies.size().?],
        0,
    );
    if (tb.Zone.grid_padding.size().? > 0) {
        @memset(
            storage.memory[tb.Zone.grid_padding.offset(0)..][0..tb.Zone.grid_padding.size().?],
            0,
        );
    }

    try std.testing.expectEqual(
        339529914272821912685300045374558551362,
        vsr.checksum(storage.memory),
    );
}
