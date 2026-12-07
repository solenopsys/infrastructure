const wt = @import("wt");
pub const envelope = @import("quic-codec").envelope;

pub const Envelope = envelope.Envelope;
pub const Address = envelope.Address;
pub const Kind = envelope.Kind;
pub const PayloadCodec = envelope.PayloadCodec;
pub const Frame = @import("quic-codec").Frame;
pub const Limits = Frame.Limits;
pub const wt_event_loop = wt.event_loop;
pub const Http1Request = wt.http1.Request;
pub const Http1 = wt.http1;
pub const Xev = wt.event_loop.Xev;

/// QUIC client backed by Wt's native QUIC client/event loop.
/// The handler declares `pub const protocol = .quic` and receives stream data
/// through `onStreamData`.
pub fn Peer(comptime Handler: type) type {
    comptime {
        if (!@hasDecl(Handler, "protocol") or Handler.protocol != .quic) {
            @compileError("QUIC Peer handlers must declare protocol = .quic");
        }
    }
    return wt.event_loop.Client(Handler);
}

/// QUIC server backed by Wt. Raw QUIC service handlers use Wt's
/// `protocol = .webtransport` plus `raw_quic = true` mode and an explicit ALPN.
pub fn Server(comptime Handler: type) type {
    comptime {
        if (!@hasDecl(Handler, "protocol") or Handler.protocol != .webtransport) {
            @compileError("QUIC Server handlers must declare protocol = .webtransport");
        }
        if (!@hasDecl(Handler, "raw_quic") or !Handler.raw_quic) {
            @compileError("QUIC Server handlers must declare raw_quic = true");
        }
    }
    return wt.event_loop.Server(Handler);
}

pub const ClientConfig = wt.event_loop.ClientConfig;
pub const ServerConfig = wt.event_loop.Config;
pub const ClientSession = wt.event_loop.ClientSession;
pub const Session = wt.event_loop.Session;

pub const client = @import("client.zig");
