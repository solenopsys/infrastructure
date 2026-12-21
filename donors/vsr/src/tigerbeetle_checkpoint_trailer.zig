//! TigerBeetle checkpoint trailer specialization with LSM table metadata.
const vsr = @import("vsr");
const tb = @import("tigerbeetle.zig");

pub fn Type(comptime Storage: type) type {
    return vsr.checkpoint_trailer.CheckpointTrailerTypeWithTableInfoAndCheckpoint(
        Storage,
        true,
        tb.lsm.schema.ManifestNode.TableInfo,
        tb.lsm.schema.TableIndex,
        tb.Checkpoint,
    );
}
