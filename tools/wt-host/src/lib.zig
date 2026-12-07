// Public API re-exports for the quic-zig library.
pub const sys = @import("wt-platform");
pub const sockaddr = @import("sockaddr.zig");
pub const io_compat = @import("wt-core").io_compat;
pub const packet = @import("wt-core").quic_packet;
pub const frame = @import("wt-core").quic_frame;
pub const connection = @import("wt-core").connection;
pub const connection_manager = @import("wt-core").connection_manager;
pub const crypto = @import("wt-core").quic_crypto;
pub const aes_gcm = @import("wt-core").quic_aes_gcm;
pub const tls13 = @import("wt-core").tls13;
pub const mont = @import("wt-core").quic_mont;
pub const ecdsa_p256 = @import("wt-core").quic_ecdsa_p256;
pub const ca_bundle = @import("quic/ca_bundle.zig");
pub const ecn_socket = @import("quic/ecn_socket.zig");
pub const transport_params = @import("wt-core").quic_transport_params;
pub const stateless_reset = @import("wt-core").quic_stateless_reset;
pub const h3 = @import("wt-core").h3_connection;
pub const h0 = @import("wt-core").h0_connection;
pub const http1 = @import("http1/server.zig");
pub const h2 = @import("wt-core").h2_root;
pub const tls_server = @import("tls/server.zig");
pub const tls_client = @import("tls/client.zig");
pub const qpack = @import("wt-core").h3_qpack;
pub const webtransport = @import("wt-core").webtransport_session;
pub const webtransport_flow_control = @import("wt-core").webtransport_flow_control;
pub const webtransport_protocol = @import("wt-core").webtransport_protocol;
pub const quic_lb = @import("wt-core").quic_quic_lb;
pub const event_loop = @import("event_loop.zig");
pub const p2p = @import("p2p/root.zig");
pub const moq = struct {
    pub const wire = @import("wt-core").moq_wire;
    pub const message = @import("wt-core").moq_message;
    pub const message_codes = @import("wt-core").moq_message_codes;
    pub const object = @import("wt-core").moq_object;
    pub const track = @import("wt-core").moq_track;
    pub const version = @import("wt-core").moq_version;
    pub const url = @import("wt-core").moq_url;
    pub const session = @import("wt-core").moq_session;

    /// moq-lite (draft-lcurley-moq-lite-05) — a separate wire format from
    /// the IETF draft above, sharing only the transport underneath.
    pub const lite = struct {
        pub const wire = @import("wt-core").moq_lite_wire;
        pub const message = @import("wt-core").moq_lite_message;
        pub const version = @import("wt-core").moq_lite_version;
        pub const session = @import("wt-core").moq_lite_session;
    };
};
