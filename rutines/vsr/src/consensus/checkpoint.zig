//! Checkpoint scheduling policy for the VSR operation log.
//!
//! The consensus algorithm needs the WAL capacity, a checkpoint alignment,
//! the maximum prepare pipeline, and a checkpoint interval. Storage engines
//! choose those values; the scheduling and durability rules live here.
const std = @import("std");
const assert = std.debug.assert;

pub fn Type(
    comptime journal_slot_count: u64,
    comptime checkpoint_alignment_ops: u64,
    comptime checkpoint_interval_ops: u64,
    comptime pipeline_prepare_queue_max: u64,
) type {
    comptime {
        assert(checkpoint_alignment_ops > 0);
        assert(checkpoint_interval_ops > 0);
        assert(journal_slot_count > checkpoint_alignment_ops);
        assert(journal_slot_count % checkpoint_alignment_ops == 0);
        assert(checkpoint_interval_ops % checkpoint_alignment_ops == 0);
        assert(checkpoint_interval_ops + checkpoint_alignment_ops +
            pipeline_prepare_queue_max * 2 <= journal_slot_count);
        assert(checkpoint_interval_ops >= pipeline_prepare_queue_max);
        assert(checkpoint_interval_ops >= checkpoint_alignment_ops);
    }

    return struct {
        pub const journal_slots = journal_slot_count;
        pub const alignment_ops = checkpoint_alignment_ops;
        pub const interval_ops = checkpoint_interval_ops;
        pub const prepare_pipeline_max = pipeline_prepare_queue_max;

        pub fn checkpoint_after(checkpoint: u64) u64 {
            assert(valid(checkpoint));
            const result = if (checkpoint == 0)
                // Checkpoints are inclusive operation indexes.
                checkpoint_interval_ops - 1
            else
                checkpoint + checkpoint_interval_ops;
            assert(valid(result));
            return result;
        }

        pub fn trigger_for_checkpoint(checkpoint: u64) ?u64 {
            assert(valid(checkpoint));
            return if (checkpoint == 0) null else checkpoint + checkpoint_alignment_ops;
        }

        pub fn prepare_max_for_checkpoint(checkpoint: u64) ?u64 {
            assert(valid(checkpoint));
            return if (trigger_for_checkpoint(checkpoint)) |trigger|
                trigger + 2 * pipeline_prepare_queue_max
            else
                null;
        }

        pub fn durable(checkpoint: u64, commit: u64) bool {
            assert(valid(checkpoint));
            return if (trigger_for_checkpoint(checkpoint)) |trigger|
                commit > trigger + pipeline_prepare_queue_max
            else
                true;
        }

        pub fn valid(op: u64) bool {
            return op == 0 or (op + 1) % checkpoint_alignment_ops == 0;
        }
    };
}

test "checkpoint policy is configured independently of storage" {
    const Checkpoint = Type(10, 2, 4, 2);
    try std.testing.expectEqual(@as(u64, 3), Checkpoint.checkpoint_after(0));
    try std.testing.expectEqual(@as(u64, 7), Checkpoint.checkpoint_after(3));
    try std.testing.expectEqual(@as(?u64, 5), Checkpoint.trigger_for_checkpoint(3));
    try std.testing.expectEqual(@as(?u64, 9), Checkpoint.prepare_max_for_checkpoint(3));
    try std.testing.expect(!Checkpoint.durable(3, 7));
    try std.testing.expect(Checkpoint.durable(3, 8));
    try std.testing.expect(Checkpoint.valid(0));
    try std.testing.expect(Checkpoint.valid(7));
    try std.testing.expect(!Checkpoint.valid(6));
}

test "application policy uses WAL and pipeline bounds without LSM alignment" {
    const ApplicationCheckpoint = Type(256, 1, 247, 4);
    try std.testing.expectEqual(@as(u64, 246), ApplicationCheckpoint.checkpoint_after(0));
    try std.testing.expectEqual(@as(?u64, 247), ApplicationCheckpoint.trigger_for_checkpoint(246));
    try std.testing.expectEqual(@as(?u64, 255), ApplicationCheckpoint.prepare_max_for_checkpoint(246));
    try std.testing.expect(ApplicationCheckpoint.valid(246));
    try std.testing.expect(ApplicationCheckpoint.valid(247));
    try std.testing.expect(ApplicationCheckpoint.durable(246, 252));
}
