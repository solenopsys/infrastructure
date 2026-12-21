//! VSR transport: one raw QUIC bidirectional stream per peer.
//! MessageBusType uses VSR's own Header.size for message boundaries and adds
//! no second transport envelope.
pub const MessageBusType = @import("transport.zig").MessageBusType;
