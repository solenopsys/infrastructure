//! Node lifecycle protocol carried by the native WT mesh.
const std = @import("std");
const codec = @import("quic-codec");
const Frame = codec.Frame;
const envelope = codec.envelope;

const worker = @import("ptah_worker.zig");
pub const set_id = worker.set_id;
pub const service = "ptah";
pub const Method = enum {
    status,
    deploy,
    stop,

    pub fn parse(name: []const u8) ?Method {
        inline for (std.enums.values(Method)) |field| {
            if (std.mem.eql(u8, name, @tagName(field))) return field;
        }
        return null;
    }
};
pub const limits: Frame.Limits = .{ .max_envelope_bytes = 512, .max_payload_bytes = 16 };
pub const Request = struct { method: Method, id: [8]u8 };
pub const Response = enum(u8) { stopped = 0, running = 1, unavailable = 2 };
pub const reopened_flag: u8 = 0x80;

pub fn encode(buffer: []u8, kind: envelope.Kind, method: Method, id: *const [8]u8, value: u8) ![]const u8 {
    if (buffer.len < Frame.header_size + 2) return error.NoSpaceLeft;
    const env: envelope.Envelope = .{ .kind = kind, .request_id = id, .method = @tagName(method), .to = .{ .service = service }, .codec = .raw, .fin = true };
    const body = try envelope.encode(&env, buffer[Frame.header_size .. buffer.len - 2]);
    std.mem.writeInt(u32, buffer[0..4], @intCast(body.len), .big);
    std.mem.writeInt(u32, buffer[4..8], 2, .big);
    buffer[Frame.header_size + body.len ..][0..2].* = .{ set_id, value };
    return buffer[0 .. Frame.header_size + body.len + 2];
}

pub fn decode(bytes: []const u8) !struct { kind: envelope.Kind, request: Request, value: u8 } {
    const decoded = (try Frame.decode(bytes, limits)) orelse return error.InvalidFrame;
    if (decoded.consumed != bytes.len or decoded.message.payload.len != 2 or decoded.message.payload[0] != set_id)
        return error.InvalidFrame;
    const env = try envelope.decode(decoded.message.envelope);
    if (env.version != envelope.envelope_version or env.codec != .raw or !env.fin or env.request_id.len != 8 or
        !std.mem.eql(u8, env.to.service, service) or (env.kind != .request and env.kind != .response))
        return error.InvalidEnvelope;
    return .{
        .kind = env.kind,
        .request = .{ .method = Method.parse(env.method) orelse return error.UnknownMethod, .id = env.request_id[0..8].* },
        .value = decoded.message.payload[1],
    };
}

pub fn legacyAssignmentKey(index: u8) [5]u8 {
    return .{ 'p', 't', 'a', 'h', index };
}

const rt = @import("rutineset");
pub const Agent = struct {
    ready: bool = false,
    probe_pending: bool = false,

    pub fn observe(self: *Agent, message: rt.Message) bool {
        if (message.source != worker.secondary or message.kind != worker.ready) return false;
        self.ready = true;
        return true;
    }

    pub fn reconcile(self: *Agent, context: rt.Context, desired: bool) rt.Error!bool {
        const changed = context.isRunning(set_id) != desired;
        if (changed) {
            if (desired) {
                try context.start(set_id);
            } else {
                try context.stop(set_id);
            }
            self.ready = false;
            self.probe_pending = desired;
        }
        if (desired and self.probe_pending) {
            context.send(.{ .target = worker.primary, .kind = worker.check }) catch |err| switch (err) {
                error.QueueFull => return error.Busy,
                else => return err,
            };
            self.probe_pending = false;
        }
        return changed;
    }
};
