//! Snapshot adapter for an application that transfers its own durable state.
//!
//! The VSR replica still checkpoints its protocol metadata locally. Application
//! data is not encoded as Grid tables; the application restores its database
//! through `application.StateMachine.restore_through`.
const std = @import("std");

pub fn Type(
    comptime StateMachine: type,
    comptime BlockType: type,
    comptime CheckpointTrailer: type,
    comptime GridType: type,
) type {
    const ScrubberBackend = @import("consensus/grid_metadata_scrubber.zig").Type(
        GridType,
        CheckpointTrailer,
        BlockType,
    );

    return struct {
        pub const has_tables = false;
        pub const TableIterator = struct {};
        pub const TableIndex = void;
        /// Application snapshots are restored by the application callback and
        /// do not participate in VSR table-transfer synchronization.
        pub const TableInfo = void;
        pub const Scrubber = ScrubberBackend;
        pub fn scan_stash_blocks_count() usize {
            return 0;
        }

        pub fn repair_table_value_blocks_max() usize {
            return 0;
        }

        pub fn table_level_count() usize {
            return 0;
        }

        pub fn table_level(_: TableInfo) usize {
            unreachable;
        }

        pub const BlockCounts = struct {
            table_index: u64 = 0,
            table_values: u64 = 0,
            backend_metadata: u64 = 0,

            pub fn total(counts: @This()) u64 {
                return counts.table_index + counts.table_values + counts.backend_metadata;
            }
        };

        pub fn table_next(_: *const StateMachine, _: *TableIterator) ?TableInfo {
            return null;
        }

        pub fn contains_table(_: *const StateMachine, _: *const TableInfo) bool {
            return false;
        }

        pub fn backend_opened(_: *const StateMachine) bool {
            return true;
        }

        pub fn block_counts(_: *const StateMachine) BlockCounts {
            return .{};
        }

        pub fn snapshot_stash_blocks_count() usize {
            return 0;
        }

        pub fn blocks_released_before_checkpoint_durable_max() usize {
            return 0;
        }

        pub fn init_scrubber(
            _: *StateMachine,
            grid: *GridType,
            allocator: std.mem.Allocator,
            client_sessions_checkpoint: *const CheckpointTrailer,
        ) error{}!Scrubber {
            return Scrubber.init(allocator, grid, client_sessions_checkpoint);
        }

        pub fn backend_resources_free(_: *const StateMachine) usize {
            return 0;
        }
    };
}
