//! Native linked media routines. No host I/O or dynamic loader.
const std = @import("std");
pub const Gateway = @import("gateway.zig");
pub const Application = @import("app.zig").Application;
pub const Notice = @import("app.zig").Notice;
pub const Endpoints = @import("app.zig").Endpoints;
pub const HostHTTPS = @import("providers/https.zig");
pub const Routine = @import("routine.zig");
pub const Network = @import("network.zig");
pub const Peer = @import("rtc/peer.zig");
pub const Identity = @import("rtc/dtls.zig").Identity;
pub const Dialog = @import("sip/dialog.zig");
pub const OpenAI = @import("providers/openai.zig");
pub const WebM = @import("media/webm.zig");
pub const Stream = @import("media/stream.zig").Stream;
pub const std_options: std.Options = .{ .logFn = discardLog };
pub fn discardLog(comptime _: std.log.Level, comptime _: @EnumLiteral(), comptime _: []const u8, _: anytype) void {}

// A stable entry for native owners that link the archive and install a descriptor.
export fn revolution_media_descriptor(state: *Routine, endpoint: u16, out: *@import("rutineset").Routine) void {
    out.* = state.descriptor(endpoint);
}

pub const Role = Routine.Role;
pub const Options = @import("app.zig").Options;
pub const LlmTransport = @import("workers/llm.zig").Transport;
pub const LlmResult = @import("workers/llm.zig").Result;
pub const Background = @import("workers/background.zig");
pub const Executor = @import("workers/executor.zig");
