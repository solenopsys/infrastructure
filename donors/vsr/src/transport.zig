//! VSR transport boundary. Behemoth and the standalone VSR runtime use the
//! shared QUIC message bus implementation exported by this package.
pub const MessageBusType = @import("message_bus_quic.zig").MessageBusType;
