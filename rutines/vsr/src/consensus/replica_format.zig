const std = @import("std");
const assert = std.debug.assert;

const constants = @import("../constants.zig");
const stdx = @import("stdx");
const vsr = @import("../core.zig");
const Header = vsr.Header;
const SuperBlockHeader = @import("./superblock.zig").SuperBlockHeader;
const superblock_copy_size = @import("./superblock.zig").superblock_copy_size;

/// Initialize the TigerBeetle replica's data file.
pub fn format(
    comptime Storage: type,
    gpa: std.mem.Allocator,
    storage: *Storage,
    options: vsr.SuperBlockType(Storage).FormatOptions,
) !void {
    const ReplicaFormat = ReplicaFormatType(Storage);
    const SuperBlock = vsr.SuperBlockType(Storage);

    var superblock = try SuperBlock.init(gpa, storage, .{
        .storage_size_limit = Storage.storage_size_min,
    });
    defer superblock.deinit(gpa);

    var replica_format = try ReplicaFormat.init(gpa);
    defer replica_format.deinit(gpa);

    try replica_format.queue_format_wal(options.cluster, storage);
    replica_format.format_and_tick(storage, &superblock, options);
    replica_format.flush_and_tick(storage);
    replica_format.verify_writes();
}

/// When formatting, we write:
/// * constants.journal_slot_count many prepares,
/// * 1 write that contains all of the headers.
pub const writes_max = constants.journal_slot_count + 1;

fn ReplicaFormatType(comptime Storage: type) type {
    const SuperBlock = vsr.SuperBlockType(Storage);
    return struct {
        const ReplicaFormat = @This();

        const Write = struct {
            write: Storage.Write = undefined,
            replica_format: *ReplicaFormat,

            issued_region: vsr.StorageRegion,
            issued_buffer: []const u8,
            issued_offset: u64,
        };

        formatting: bool = false,
        formatting_superblock: bool = false,
        superblock_context: SuperBlock.Context = undefined,

        writes: [writes_max]Write = undefined,
        writes_pending: u64 = 0,

        sectors_written: std.DynamicBitSetUnmanaged,
        arena: std.heap.ArenaAllocator,

        flush: Storage.Flush = undefined,

        fn init(gpa: std.mem.Allocator) !ReplicaFormat {
            var sectors_written = try std.DynamicBitSetUnmanaged.initEmpty(
                gpa,
                @divExact(Storage.storage_size_min, constants.sector_size),
            );
            errdefer sectors_written.deinit(gpa);

            var arena = std.heap.ArenaAllocator.init(gpa);
            errdefer arena.deinit();

            return .{
                .sectors_written = sectors_written,
                .arena = arena,
            };
        }

        fn deinit(self: *ReplicaFormat, gpa: std.mem.Allocator) void {
            self.arena.deinit();
            self.sectors_written.deinit(gpa);
        }

        fn queue_format_wal(
            self: *ReplicaFormat,
            cluster: u128,
            storage: *Storage,
        ) !void {
            assert(!self.formatting);
            assert(!self.formatting_superblock);

            const arena = self.arena.allocator();

            // Storage implementations may complete writes inline. Mark all
            // callbacks outstanding before issuing the first write so an
            // inline callback cannot underflow the counter or finish the
            // formatting phase before the remaining writes are submitted.
            self.formatting = true;
            self.writes_pending = writes_max;

            // The logical offset within each storage region.
            // Even though the prepare region follows the redundant header region, write prepares
            // first. This allows the test Storage to check the invariant "never write the redundant
            // header before the prepare".
            for (0..constants.journal_slot_count) |slot| {
                // Direct I/O requires the buffer to be sector-aligned. Allocate a buffer for each
                // sector in the arena, so they can be written concurrently.
                const header_buffer = try arena.alignedAlloc(
                    u8,
                    .fromByteUnits(constants.sector_size),
                    constants.sector_size,
                );
                const header: *Header.Prepare = std.mem.bytesAsValue(
                    Header.Prepare,
                    header_buffer,
                );
                header.* = slot_header(cluster, slot);
                assert(header.valid_checksum());

                const prepare_offset = slot * constants.message_size_max;
                assert(prepare_offset <= constants.journal_size_prepares);
                assert(prepare_offset % @sizeOf(Header) == 0);
                assert(prepare_offset % constants.sector_size == 0);

                // Zero padding to produce identical checksums of an empty datafile, not because
                // it's required for correctness.
                const header_padding = header_buffer[@sizeOf(Header.Prepare)..];
                @memset(header_padding, 0);
                assert(stdx.zeroed(header_padding));

                if (header.op == 0) {
                    assert(header.operation == .root);
                } else {
                    assert(header.operation == .reserved);
                }

                self.writes[slot] = .{
                    .replica_format = self,
                    .issued_region = .wal_prepares,
                    .issued_buffer = header_buffer,
                    .issued_offset = prepare_offset,
                };

                storage.write_sectors(
                    write_sectors_callback,
                    &self.writes[slot].write,
                    header_buffer,
                    .wal_prepares,
                    prepare_offset,
                );
            }

            // Direct I/O requires the buffer to be sector-aligned. Unlike the Prepares above that
            // require a buffer per prepare, since they are spread out with zeros inbetween, the
            // headers zone is contiguous so a single buffer will do.
            //
            // There might be padding, so allocate []u8 instead of []Header.Prepare.
            const headers_buffer = try arena.alignedAlloc(
                u8,
                .fromByteUnits(constants.sector_size),
                vsr.sector_ceil(constants.journal_size_headers),
            );

            for (0..constants.journal_slot_count) |slot| {
                const header_buffer =
                    headers_buffer[slot * @sizeOf(Header.Prepare) ..][0..@sizeOf(Header.Prepare)];
                const header: *Header.Prepare = @alignCast(
                    std.mem.bytesAsValue(Header.Prepare, header_buffer),
                );
                header.* = slot_header(cluster, slot);
                assert(header.valid_checksum());

                if (header.op == 0) {
                    assert(header.operation == .root);
                } else {
                    assert(header.operation == .reserved);
                }
            }

            // Zero padding to produce identical checksums of an empty datafile, not because it's
            // required for correctness.
            const headers_padding =
                headers_buffer[constants.journal_slot_count * @sizeOf(Header.Prepare) ..];
            @memset(headers_padding, 0);
            assert(stdx.zeroed(headers_padding));

            const headers_write_index = constants.journal_slot_count;
            self.writes[headers_write_index] = .{
                .replica_format = self,
                .issued_region = .wal_headers,
                .issued_buffer = headers_buffer,
                .issued_offset = 0,
            };
            storage.write_sectors(
                write_sectors_callback,
                &self.writes[headers_write_index].write,
                headers_buffer,
                .wal_headers,
                0,
            );
        }

        fn format_and_tick(
            self: *ReplicaFormat,
            storage: *Storage,
            superblock: *SuperBlock,
            superblock_options: SuperBlock.FormatOptions,
        ) void {
            assert(self.writes_pending <= writes_max);
            while (self.formatting) storage.run();

            self.formatting_superblock = true;
            superblock.format(
                format_superblock_callback,
                &self.superblock_context,
                superblock_options,
            );
            while (self.formatting_superblock) storage.run();
        }

        fn flush_and_tick(self: *ReplicaFormat, storage: *Storage) void {
            assert(!self.formatting);
            assert(!self.formatting_superblock);
            assert(self.writes_pending == 0);

            self.formatting = true;
            storage.flush_sectors(flush_callback, &self.flush);
            while (self.formatting) storage.run();
        }

        fn flush_callback(flush: *Storage.Flush) void {
            const self: *ReplicaFormat = @alignCast(@fieldParentPtr("flush", flush));
            assert(self.formatting);

            self.formatting = false;
        }

        fn write_sectors_callback(storage_write: *Storage.Write) void {
            const write: *Write = @fieldParentPtr("write", storage_write);
            const self = write.replica_format;

            assert(self.formatting);
            assert(!self.formatting_superblock);

            self.writes_pending -= 1;

            const region_base_sector: u64 = switch (write.issued_region) {
                .wal_headers => 0,
                .wal_prepares => constants.journal_size_headers / constants.sector_size,
                else => unreachable,
            };
            const sector_offset = region_base_sector +
                @divExact(write.issued_offset, constants.sector_size);
            const sector_count = @divExact(write.issued_buffer.len, constants.sector_size);

            for (sector_offset..sector_offset + sector_count) |sector| {
                self.sectors_written.set(sector);
            }

            if (self.writes_pending == 0) {
                self.formatting = false;
            }
        }

        fn format_superblock_callback(superblock_context: *SuperBlock.Context) void {
            const self: *ReplicaFormat =
                @alignCast(@fieldParentPtr("superblock_context", superblock_context));
            assert(!self.formatting);
            assert(self.formatting_superblock);
            self.formatting_superblock = false;
        }

        fn verify_writes(self: *ReplicaFormat) void {
            assert(!self.formatting);
            assert(!self.formatting_superblock);
            assert(self.writes_pending == 0);

            assert(self.sectors_written.count() > 0);
            assert(self.sectors_written.capacity() ==
                @divExact(Storage.storage_size_min, constants.sector_size));

            // Every header sector is initialized, and each prepare occupies
            // only its first sector. These checks use logical region offsets;
            // the backend controls where regions live physically.
            const header_sectors = constants.journal_size_headers / constants.sector_size;
            const prepare_sectors = constants.journal_size_prepares / constants.sector_size;
            const prepare_stride = constants.message_size_max / constants.sector_size;
            for (0..self.sectors_written.capacity()) |sector| {
                const expected = if (sector < header_sectors)
                    true
                else if (sector < header_sectors + prepare_sectors)
                    (sector - header_sectors) % prepare_stride == 0
                else
                    false;
                assert(self.sectors_written.isSet(sector) == expected);
            }
        }
    };
}

pub fn slot_header(cluster: u128, slot: u64) Header.Prepare {
    assert(slot < constants.journal_slot_count);
    assert(slot * @sizeOf(Header.Prepare) < constants.journal_size_headers);
    assert(slot * constants.message_size_max < constants.journal_size_prepares);
    assert(@sizeOf(Header.Prepare) < constants.sector_size);

    return if (slot == 0)
        Header.Prepare.root(cluster)
    else
        Header.Prepare.reserve(cluster, slot);
}

test slot_header {
    const allocator = std.testing.allocator;

    const header_buffer = try allocator.create(Header.Prepare);
    defer allocator.destroy(header_buffer);

    for (0..constants.journal_slot_count) |slot| {
        const header = slot_header(0, slot);

        try std.testing.expect(header.valid_checksum());
        try std.testing.expect(header.valid_checksum_body(&[0]u8{}));
        try std.testing.expectEqual(header.invalid(), null);
        try std.testing.expectEqual(header.cluster, 0);
        try std.testing.expectEqual(header.op, slot);
        try std.testing.expectEqual(header.size, @sizeOf(vsr.Header));
        try std.testing.expectEqual(header.command, .prepare);
        if (slot == 0) {
            try std.testing.expectEqual(header.operation, .root);
        } else {
            try std.testing.expectEqual(header.operation, .reserved);
        }
    }
}
