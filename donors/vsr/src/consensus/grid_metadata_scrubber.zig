//! Scrub Grid checkpoint metadata without depending on an application LSM.
//!
//! Application-owned state is recovered by the application snapshot boundary.
//! The VSR Grid still contains free-set and client-session checkpoint blocks,
//! so those blocks must retain the normal background checksum scrub/repair.
const std = @import("std");

pub fn Type(comptime Grid: type, comptime CheckpointTrailer: type, comptime BlockType: type) type {
    return struct {
        const Scrubber = @This();
        pub const reads_max = 1;

        pub const BlockId = struct {
            block_checksum: u128,
            block_address: u64,
            block_type: BlockType,
        };

        pub const BlockStatus = enum { repair, ok, canceled, released };
        pub const ReadResult = struct {
            status: BlockStatus,
            block: BlockId,
        };
        pub const Tour = enum {
            init,
            free_set_blocks_acquired,
            free_set_blocks_released,
            client_sessions,
            done,
        };

        grid: *Grid,
        client_sessions_checkpoint: *const CheckpointTrailer,
        tour: Tour = .done,
        index: u32 = 0,
        read: Grid.Read = undefined,
        read_block: BlockId = undefined,
        read_status: BlockStatus = .repair,
        read_in_flight: bool = false,
        read_done: bool = false,

        pub fn init(
            _: std.mem.Allocator,
            grid: *Grid,
            client_sessions_checkpoint: *const CheckpointTrailer,
        ) error{}!Scrubber {
            return .{
                .grid = grid,
                .client_sessions_checkpoint = client_sessions_checkpoint,
            };
        }

        pub fn deinit(_: *Scrubber, _: std.mem.Allocator) void {}

        pub fn open(scrubber: *Scrubber, _: anytype) void {
            scrubber.tour = .init;
            scrubber.index = 0;
        }

        pub fn cancel(scrubber: *Scrubber) void {
            if (scrubber.read_in_flight and scrubber.read_status == .repair) {
                scrubber.read_status = .canceled;
            }
            scrubber.tour = .done;
        }

        pub fn checkpoint_durable(scrubber: *Scrubber) void {
            if (!scrubber.read_in_flight or scrubber.read_status != .repair) return;
            std.debug.assert(!scrubber.grid.free_set.is_free(scrubber.read.address));
            if (scrubber.grid.free_set
                .to_be_freed_at_checkpoint_durability(scrubber.read.address))
            {
                scrubber.read_status = .released;
            }
        }

        pub fn read_next(scrubber: *Scrubber) bool {
            if (scrubber.read_in_flight or scrubber.read_done) return false;
            const block = scrubber.tour_next() orelse return false;
            scrubber.read_block = block;
            scrubber.read_status = .repair;
            scrubber.read_in_flight = true;
            scrubber.grid.read_block(
                .{ .from_local_storage = read_callback },
                &scrubber.read,
                block.block_address,
                block.block_checksum,
                .{ .cache_read = false, .cache_write = false },
            );
            return true;
        }

        fn read_callback(read: *Grid.Read, result: Grid.ReadBlockResult) void {
            const scrubber: *Scrubber = @fieldParentPtr("read", read);
            std.debug.assert(scrubber.read_in_flight);
            if (result == .valid and scrubber.read_status == .repair) {
                scrubber.read_status = .ok;
            }
            scrubber.read_done = true;
        }

        pub fn read_result_next(scrubber: *Scrubber) ?ReadResult {
            if (!scrubber.read_done) return null;
            const result: ReadResult = .{
                .status = scrubber.read_status,
                .block = scrubber.read_block,
            };
            scrubber.read_done = false;
            scrubber.read_in_flight = false;
            return result;
        }

        pub fn wrap(scrubber: *Scrubber) void {
            std.debug.assert(scrubber.tour == .done);
            scrubber.tour = .init;
            scrubber.index = 0;
        }

        fn tour_next(scrubber: *Scrubber) ?BlockId {
            if (scrubber.tour == .init) {
                scrubber.tour = .free_set_blocks_acquired;
                scrubber.index = 0;
            }

            while (true) switch (scrubber.tour) {
                .init => unreachable,
                .free_set_blocks_acquired => {
                    const trailer = &scrubber.grid.free_set_checkpoint_blocks_acquired;
                    if (trailer.callback != .none) return null;
                    if (scrubber.index < trailer.block_count()) {
                        defer scrubber.index += 1;
                        return .{
                            .block_address = trailer.block_addresses[scrubber.index],
                            .block_checksum = trailer.block_checksums[scrubber.index],
                            .block_type = .free_set,
                        };
                    }
                    scrubber.tour = .free_set_blocks_released;
                    scrubber.index = 0;
                },
                .free_set_blocks_released => {
                    const trailer = &scrubber.grid.free_set_checkpoint_blocks_released;
                    if (trailer.callback != .none) return null;
                    if (scrubber.index < trailer.block_count()) {
                        defer scrubber.index += 1;
                        return .{
                            .block_address = trailer.block_addresses[scrubber.index],
                            .block_checksum = trailer.block_checksums[scrubber.index],
                            .block_type = .free_set,
                        };
                    }
                    scrubber.tour = .client_sessions;
                    scrubber.index = 0;
                },
                .client_sessions => {
                    const trailer = scrubber.client_sessions_checkpoint;
                    if (trailer.callback != .none) return null;
                    if (scrubber.index < trailer.block_count()) {
                        defer scrubber.index += 1;
                        return .{
                            .block_address = trailer.block_addresses[scrubber.index],
                            .block_checksum = trailer.block_checksums[scrubber.index],
                            .block_type = .client_sessions,
                        };
                    }
                    scrubber.tour = .done;
                },
                .done => return null,
            };
        }
    };
}

const TestBlockType = enum { free_set, client_sessions };

const TestTrailer = struct {
    const Callback = enum { none, pending };

    callback: Callback = .none,
    block_addresses: [1]u64 = .{0},
    block_checksums: [1]u128 = .{0},
    count: u32 = 0,

    fn block_count(trailer: *const TestTrailer) u32 {
        return trailer.count;
    }
};

const TestGrid = struct {
    const Read = struct { address: u64, checksum: u128 };
    const ReadBlockResult = union(enum) { valid: void, invalid_checksum: void };
    const ReadBlockCallback = union(enum) {
        from_local_storage: *const fn (*Read, ReadBlockResult) void,
    };
    const FreeSet = struct {
        release_on_checkpoint: bool = false,

        fn is_free(_: *const FreeSet, _: u64) bool {
            return false;
        }

        fn to_be_freed_at_checkpoint_durability(set: *const FreeSet, _: u64) bool {
            return set.release_on_checkpoint;
        }
    };

    free_set: FreeSet = .{},
    free_set_checkpoint_blocks_acquired: TestTrailer = .{},
    free_set_checkpoint_blocks_released: TestTrailer = .{},
    corrupt: bool = false,

    fn read_block(
        grid: *TestGrid,
        callback: ReadBlockCallback,
        read: *Read,
        address: u64,
        checksum: u128,
        _: anytype,
    ) void {
        read.* = .{ .address = address, .checksum = checksum };
        const result: ReadBlockResult = if (grid.corrupt)
            .{ .invalid_checksum = {} }
        else
            .{ .valid = {} };
        callback.from_local_storage(read, result);
    }
};

test "metadata scrubber scans free-set and client-session checkpoint blocks" {
    const Scrubber = Type(TestGrid, TestTrailer, TestBlockType);
    var grid: TestGrid = .{
        .free_set_checkpoint_blocks_acquired = .{
            .block_addresses = .{11},
            .block_checksums = .{101},
            .count = 1,
        },
        .free_set_checkpoint_blocks_released = .{
            .block_addresses = .{22},
            .block_checksums = .{202},
            .count = 1,
        },
    };
    var sessions = TestTrailer{
        .block_addresses = .{33},
        .block_checksums = .{303},
        .count = 1,
    };
    var scrubber = try Scrubber.init(std.testing.allocator, &grid, &sessions);
    defer scrubber.deinit(std.testing.allocator);
    var prng: u8 = 0;
    scrubber.open(&prng);

    const expected = [_]struct { address: u64, checksum: u128, block_type: TestBlockType }{
        .{ .address = 11, .checksum = 101, .block_type = .free_set },
        .{ .address = 22, .checksum = 202, .block_type = .free_set },
        .{ .address = 33, .checksum = 303, .block_type = .client_sessions },
    };
    for (expected) |block| {
        try std.testing.expect(scrubber.read_next());
        const result = scrubber.read_result_next().?;
        try std.testing.expectEqual(Scrubber.BlockStatus.ok, result.status);
        try std.testing.expectEqual(block.address, result.block.block_address);
        try std.testing.expectEqual(block.checksum, result.block.block_checksum);
        try std.testing.expectEqual(block.block_type, result.block.block_type);
    }
    try std.testing.expect(!scrubber.read_next());
    try std.testing.expectEqual(Scrubber.Tour.done, scrubber.tour);
}

test "metadata scrubber reports corrupt checkpoint blocks to Grid repair" {
    const Scrubber = Type(TestGrid, TestTrailer, TestBlockType);
    var grid: TestGrid = .{
        .free_set_checkpoint_blocks_acquired = .{
            .block_addresses = .{44},
            .block_checksums = .{404},
            .count = 1,
        },
        .corrupt = true,
    };
    var sessions: TestTrailer = .{};
    var scrubber = try Scrubber.init(std.testing.allocator, &grid, &sessions);
    defer scrubber.deinit(std.testing.allocator);
    scrubber.open(&grid);

    try std.testing.expect(scrubber.read_next());
    const result = scrubber.read_result_next().?;
    try std.testing.expectEqual(Scrubber.BlockStatus.repair, result.status);
    try std.testing.expectEqual(@as(u64, 44), result.block.block_address);
}

test "metadata scrubber cancels an in-flight repair when checkpoint state changes" {
    const Scrubber = Type(TestGrid, TestTrailer, TestBlockType);
    var grid: TestGrid = .{
        .free_set_checkpoint_blocks_acquired = .{
            .block_addresses = .{55},
            .block_checksums = .{505},
            .count = 1,
        },
        .corrupt = true,
    };
    var sessions: TestTrailer = .{};
    var scrubber = try Scrubber.init(std.testing.allocator, &grid, &sessions);
    defer scrubber.deinit(std.testing.allocator);
    scrubber.open(&grid);

    try std.testing.expect(scrubber.read_next());
    scrubber.cancel();
    const result = scrubber.read_result_next().?;
    try std.testing.expectEqual(Scrubber.BlockStatus.canceled, result.status);
    try std.testing.expectEqual(Scrubber.Tour.done, scrubber.tour);
}

test "metadata scrubber skips repair for blocks released at checkpoint durability" {
    const Scrubber = Type(TestGrid, TestTrailer, TestBlockType);
    var grid: TestGrid = .{
        .free_set = .{ .release_on_checkpoint = true },
        .free_set_checkpoint_blocks_acquired = .{
            .block_addresses = .{66},
            .block_checksums = .{606},
            .count = 1,
        },
        .corrupt = true,
    };
    var sessions: TestTrailer = .{};
    var scrubber = try Scrubber.init(std.testing.allocator, &grid, &sessions);
    defer scrubber.deinit(std.testing.allocator);
    scrubber.open(&grid);

    try std.testing.expect(scrubber.read_next());
    scrubber.checkpoint_durable();
    const result = scrubber.read_result_next().?;
    try std.testing.expectEqual(Scrubber.BlockStatus.released, result.status);
}
