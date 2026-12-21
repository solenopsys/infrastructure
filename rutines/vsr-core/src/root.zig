//! Experimental replicated command log and its host interfaces.
//! See README.md for integration and recovery limitations.

/// The application persists the operation watermark atomically with its state.
/// Replaying an already applied operation must be idempotent.
pub const Application = struct {
    context: *anyopaque,
    apply: *const fn (context: *anyopaque, operation: u64, command: []const u8) bool,
    restore_through: *const fn (context: *anyopaque, operation: u64) void,
};

/// Adapter for applications already using the embedded callback shape.
pub const application = struct {
    pub const StateMachine = struct {
        context: ?*anyopaque = null,
        apply: ?*const fn (?*anyopaque, u64, []const u8) bool = null,
        recovery_context: ?*anyopaque = null,
        restore_through: ?*const fn (?*anyopaque, u64) void = null,
    };
};

/// Reads and writes use byte offsets. A successful flush makes preceding
/// writes durable; errors must prevent acknowledgement to the client.
pub const Device = struct {
    context: *anyopaque,
    read: *const fn (context: *anyopaque, offset: u64, bytes: []u8) anyerror!void,
    write: *const fn (context: *anyopaque, offset: u64, bytes: []const u8) anyerror!void,
    flush: *const fn (context: *anyopaque) anyerror!void,
};

/// The host owns message delivery and the storage backing these bytes.
pub const Transport = struct {
    context: *anyopaque,
    send: *const fn (context: *anyopaque, replica: u8, bytes: []const u8) void,
};

/// Optional application-level snapshot transfer for followers lagging behind
/// a compacted ring WAL (e.g. shipping a Behemoth root hash or state blob).
pub const Snapshot = struct {
    context: *anyopaque,
    /// Fills `out` with an opaque snapshot descriptor for the current applied state
    /// and returns the populated slice.
    capture: *const fn (context: *anyopaque, out: []u8) anyerror![]const u8,
    /// Installs a snapshot at `operation` into the application synchronously.
    /// Returning `false` rejects or defers installation.
    install: *const fn (context: *anyopaque, operation: u64, data: []const u8) anyerror!bool,
};

pub const Membership = @import("membership.zig").Membership;
pub const Journal = @import("journal.zig").Journal;
pub const consensus = @import("consensus.zig");
pub const Store = @import("store.zig").Store;
pub const wire = @import("wire.zig");
pub const Replica = @import("replica.zig").Replica;
pub const Messaging = @import("messaging.zig").Messaging;

test {
    _ = @import("membership.zig");
    _ = @import("journal.zig");
    _ = @import("consensus.zig");
    _ = @import("store.zig");
    _ = @import("wire.zig");
    _ = @import("replica.zig");
    _ = @import("messaging.zig");
}

const std = @import("std");
