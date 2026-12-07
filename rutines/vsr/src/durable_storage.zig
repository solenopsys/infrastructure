//! Durable storage entry points for the VSR protocol.
//!
//! ReplicaType is generic over its storage implementation. A backend must
//! provide the storage operations consumed by Grid, SuperBlock, client
//! sessions, and the journal, and must preserve their ordering and durability
//! semantics. The TigerBeetle file adapter is exposed from `tigerbeetle.zig`;
//! it is not a backend-neutral storage engine.
/// Adapter for replicas that do not keep the optional disaster-recovery AOF.
/// Replica still owns the durable WAL; this adapter exists only to satisfy the
/// optional AOF contract when a generic ReplicaType is instantiated.
pub const NoopAOF = struct {
    pub fn write(_: *NoopAOF, _: anytype) error{}!void {}

    pub fn sync(_: *NoopAOF) void {}

    pub fn checkpoint(
        _: *NoopAOF,
        replica: *anyopaque,
        callback: *const fn (*anyopaque) void,
    ) void {
        callback(replica);
    }
};

pub const durable_log = struct {
    pub const Ring = @import("consensus/journal_storage.zig").Ring;
    pub const JournalType = @import("consensus/journal.zig").JournalType;

    /// Maps logical WAL rings onto TigerBeetle's physical WAL zones.
    pub fn TigerBeetleStorageType(comptime Storage: type) type {
        const vsr = @import("core.zig");
        return @import("consensus/journal_storage.zig").TigerBeetleType(
            Storage,
            vsr.StorageRegion,
        );
    }
};
