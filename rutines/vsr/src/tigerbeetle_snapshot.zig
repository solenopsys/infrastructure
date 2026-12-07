//! TigerBeetle's grid/Forest snapshot backend for the generic VSR replica.
//!
//! This adapter preserves the historical LSM table-transfer and grid scrub
//! format. Other state machines may provide a different SnapshotBackendType
//! to ReplicaType without implementing TigerBeetle's StateMachine API.
const tb = @import("tigerbeetle.zig");
const std = @import("std");
const stdx = @import("stdx");
const vsr = @import("vsr");
const GridScrubberType = tb.GridScrubberType;
const ForestTableIteratorType = @import("lsm/forest_table_iterator.zig").ForestTableIteratorType;

pub fn SnapshotBackendType(comptime StateMachine: type) type {
    const Forest = StateMachine.Forest;

    return struct {
        pub const has_tables = true;
        pub const TableInfo = @import("lsm/schema.zig").ManifestNode.TableInfo;
        pub const TableIndex = @import("lsm/schema.zig").TableIndex;
        pub const TableIterator = ForestTableIteratorType(Forest);
        pub const Scrubber = GridScrubberType(Forest, vsr.constants.grid_scrubber_reads_max);

        pub fn scan_stash_blocks_count() usize {
            return @as(usize, vsr.constants.lsm_scans_max) * vsr.constants.lsm_levels * 2;
        }

        pub fn repair_table_value_blocks_max() usize {
            return vsr.constants.lsm_table_value_blocks_max;
        }

        pub fn table_level_count() usize {
            return vsr.constants.lsm_levels;
        }

        pub fn table_level(table: TableInfo) usize {
            return table.label.level;
        }

        pub const BlockCounts = struct {
            table_index: u64,
            table_values: u64,
            backend_metadata: u64,

            pub fn total(counts: BlockCounts) u64 {
                return counts.table_index + counts.table_values + counts.backend_metadata;
            }
        };

        pub fn table_next(
            state_machine: *const StateMachine,
            iterator: *TableIterator,
        ) ?TableInfo {
            return iterator.next(&state_machine.forest);
        }

        pub fn contains_table(
            state_machine: *const StateMachine,
            table: *const TableInfo,
        ) bool {
            return state_machine.forest.contains_table(table);
        }

        pub fn checkpoint_metadata(
            state_machine: *const StateMachine,
        ) tb.ManifestReferences {
            return state_machine.forest.manifest_log.checkpoint_references();
        }

        pub fn backend_opened(state_machine: *const StateMachine) bool {
            return state_machine.forest.manifest_log.opened;
        }

        pub fn block_counts(state_machine: *const StateMachine) BlockCounts {
            var counts: BlockCounts = .{
                .table_index = 0,
                .table_values = 0,
                .backend_metadata = @intCast(state_machine.forest.manifest_log.log_block_checksums.count),
            };
            var iterator = TableIterator{};
            while (table_next(state_machine, &iterator)) |table| {
                const block_value_count = switch (Forest.tree_id_cast(table.tree_id)) {
                    inline else => |tree_id| state_machine.forest.tree_for_id_const(
                        tree_id,
                    ).block_value_count_max(),
                };
                counts.table_index += 1;
                counts.table_values += stdx.div_ceil(table.value_count, block_value_count);
            }
            return counts;
        }

        pub fn snapshot_stash_blocks_count() usize {
            return Forest.manifest_log_compaction_pace.blocks_count();
        }

        pub fn blocks_released_before_checkpoint_durable_max() usize {
            return Forest.compaction_blocks_released_per_pipeline_max();
        }

        pub fn init_scrubber(
            state_machine: *StateMachine,
            _: *tb.GridType(Forest.Storage),
            allocator: std.mem.Allocator,
            client_sessions_checkpoint: *const tb.CheckpointTrailerType(Forest.Storage),
        ) !Scrubber {
            return Scrubber.init(allocator, &state_machine.forest, client_sessions_checkpoint);
        }

        pub fn backend_resources_free(state_machine: *const StateMachine) usize {
            return state_machine.forest.node_pool.free.count();
        }
    };
}
