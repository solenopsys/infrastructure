//! TigerBeetle's legacy Grid specialization with LSM table-transfer metadata.
//! Keep this constructor outside consensus/grid.zig so the generic Grid API
//! does not import TigerBeetle's LSM schema.
const vsr = @import("vsr");

pub fn GridType(comptime Storage: type) type {
    return vsr.grid.GridTypeWithTableInfoAndCheckpoint(
        Storage,
        true,
        @import("lsm/schema.zig").ManifestNode.TableInfo,
        @import("lsm/schema.zig").TableIndex,
        @import("tigerbeetle.zig").Checkpoint,
    );
}
