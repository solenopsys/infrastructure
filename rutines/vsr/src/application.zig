//! Application hooks around ordered VSR commits and replica state sync.
//!
//! These hooks are the application boundary of the current engine. They do
//! not replace the engine's internal TigerBeetle state machine or its LSM
//! checkpoint transfer yet.

/// Called on each replica after a request has been committed by VSR.
///
/// `operation` is the committed VSR operation number. The callback must apply
/// the payload idempotently by operation number and persist its own apply
/// watermark with the application transaction. Its boolean becomes the
/// replicated client reply, so it must be deterministic across replicas. A
/// `false` reply does not undo the VSR commit or remove the operation from the
/// ordered log.
pub const ApplyCallback = *const fn (
    context: ?*anyopaque,
    operation: u64,
    payload: []const u8,
) bool;

/// Called during replica recovery before the VSR state machine is opened. The
/// replica passes its committed-operation watermark as `required_operation`.
///
/// Before returning, the application must durably fence its own reads/writes
/// if its state is behind that watermark. It may restore synchronously or
/// schedule application-owned snapshot/history transfer and keep the fence in
/// place until that work finishes. VSR protocol readiness does not imply that
/// application state is ready; the embedding service owns that readiness
/// barrier. The library does not transfer application snapshots itself.
pub const RestoreCallback = *const fn (
    context: ?*anyopaque,
    required_operation: u64,
) void;

/// Application-owned state machine attached to the ordered VSR command log.
///
/// `restore_through` establishes recovery through a committed operation
/// watermark. The callback may install an application snapshot and replay its
/// tail, replay full history, or schedule that work asynchronously after
/// durably fencing application traffic. The embedding service must not expose
/// application data until its own recovery barrier reaches the watermark.
pub const StateMachine = struct {
    context: ?*anyopaque = null,
    apply: ?ApplyCallback = null,
    recovery_context: ?*anyopaque = null,
    restore_through: ?RestoreCallback = null,

    /// Apply one command after the consensus log commits it. The return value
    /// is the deterministic reply bit replicated to clients.
    pub fn apply_committed(
        self: StateMachine,
        operation: u64,
        payload: []const u8,
    ) bool {
        const callback = self.apply orelse return false;
        return callback(self.context, operation, payload);
    }

    /// Return the operation watermark encoded in the VSR client reply.
    /// A rejected command remains committed in the ordered log but returns 0.
    pub fn committed_operation(
        self: StateMachine,
        operation: u64,
        payload: []const u8,
    ) u64 {
        return if (self.apply_committed(operation, payload)) operation else 0;
    }

    /// Bring application-owned state through a committed operation watermark.
    /// An absent callback means the application has no external recovery work.
    pub fn restore_committed(self: StateMachine, operation: u64) void {
        if (self.restore_through) |callback| {
            callback(self.recovery_context, operation);
        }
    }
};
