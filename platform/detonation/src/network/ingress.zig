//! Gate-owned HTTP/3 calls share the WT stream with worker control frames.
//! The top request bit distinguishes external calls from worker requests.
const std = @import("std");
const contour = @import("membrane-contour");
const http = @import("http/http_app.zig");

pub const external: u32 = 1 << 31;
pub const Route = struct {
    path: []const u8,
    service: []const u8,
};

pub const Ingress = struct {
    routes: []const Route = &.{},
    id: u64 = 0,
    deadline: i64 = 0,
    outbound: [contour.max_frame_size]u8 = undefined,
    queued: usize = 0,
    response: [contour.max_payload_size]u8 = undefined,
    result: ?http.Result = null,

    pub fn receive(self: *Ingress, reply: contour.DecodedFrame) void {
        if (reply.frame.kind != .reply or reply.frame.req_id != self.requestId() or self.result != null) return;
        @memcpy(self.response[0..reply.payload.len], reply.payload);
        self.result = .{
            .status = if (reply.frame.status == .ok) 200 else 502,
            .body = self.response[0..reply.payload.len],
        };
    }

    fn requestId(self: *const Ingress) u32 {
        return external | @as(u32, @truncate(self.id));
    }

    pub fn poll(self: *Ingress, id: u64, request: http.Request, now: i64) ?http.Result {
        if (self.id == id) {
            if (self.result) |result| return result;
            if (now < self.deadline) return null;
            self.queued = 0;
            return .{ .status = 504 };
        }
        self.id = id;
        self.queued = 0;
        self.result = null;
        var frame = contour.Frame{ .kind = .service_call, .req_id = self.requestId() };
        const target = request.target;
        const sources = "/inventory/sources/";
        const blocks = "/inventory/blocks/";
        var payload: [contour.max_payload_size]u8 = undefined;
        const call = if (std.mem.eql(u8, request.method, "GET")) blk: {
            if (std.mem.startsWith(u8, target, sources)) {
                const hex = target[sources.len..];
                if (hex.len != 64) return .{ .status = 400 };
                _ = std.fmt.hexToBytes(&frame.hash, hex) catch return .{ .status = 400 };
                break :blk "inventory.sources";
            }
            if (std.mem.startsWith(u8, target, blocks)) {
                frame.cluster_id = std.fmt.parseInt(u32, target[blocks.len..], 10) catch return .{ .status = 400 };
                break :blk "inventory.blocks";
            }
            return .{ .status = 404 };
        } else if (std.mem.eql(u8, request.method, "POST")) blk: {
            for (self.routes) |route| {
                if (std.mem.eql(u8, route.path, target))
                    break :blk std.fmt.bufPrint(&payload, "{s}\x00{s}", .{ route.service, request.body }) catch return .{ .status = 413 };
            }
            return .{ .status = 404 };
        } else return .{ .status = 405 };
        self.queued = contour.encodeFrame(frame, call, &self.outbound) catch return .{ .status = 413 };
        self.deadline = now + 5 * std.time.ns_per_s;
        return null;
    }
};
