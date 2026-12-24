//! Path-based NRPC access to the replicated settings tree.
const std = @import("std");
const kv = @import("../replicated_kv.zig");
const tree = kv.config;

const Pending = struct {
    id: u64,
    method: tree.Method,
    path: tree.Path,
    deadline: u64,
    submitted: bool = false,
    revision: ?u64 = null,
};

pub const Controller = struct {
    state: *kv.State,
    allocator: std.mem.Allocator,
    submit: *const fn (u64, []const u8) bool,
    pending: ?Pending = null,

    pub fn committed(self: *Controller, id: u64, op: u64) void {
        if (self.pending) |*pending| {
            if (pending.id == id and pending.submitted) pending.revision = op;
        }
    }

    pub fn request(self: *Controller, id: u64, name: []const u8, body: []const u8, now: u64, writer: *std.Io.Writer) !?[]const u8 {
        const method = std.meta.stringToEnum(tree.Method, name) orelse return "unknown_method";
        if (self.pending == null or self.pending.?.id != id) {
            var arena = std.heap.ArenaAllocator.init(self.allocator);
            defer arena.deinit();
            const args = tree.parseArgs(arena.allocator(), method, body) catch return "invalid_arguments";
            self.pending = .{
                .id = id,
                .method = method,
                .path = args.path,
                .deadline = now + 8 * std.time.ns_per_s,
            };
        }
        const pending = &self.pending.?;
        if (now >= pending.deadline) return "unavailable";
        if (!pending.submitted) {
            const key = tree.settings_key;
            const command = if (pending.method == .get) kv.Command.get else kv.Command.config_set;
            const header = .{ @backingInt(command), key.len, 0 } ++ key.*;
            var packet: [header.len + 6144]u8 = undefined;
            const args = if (pending.method == .set) body else "";
            if (args.len > packet.len - header.len) return "invalid_arguments";
            packet[0..header.len].* = header;
            @memcpy(packet[header.len..][0..args.len], args);
            pending.submitted = self.submit(id, packet[0 .. header.len + args.len]);
            return null;
        }
        const op = pending.revision orelse return null;
        if (op == 0) return "unavailable";
        if (self.state.operation() < op) return null;
        if (pending.method == .set) {
            const accepted = self.state.settingsUpdateAccepted(op) catch return "unavailable";
            if (!accepted) return "update_rejected";
            try std.json.Stringify.value(.{ .revision = op }, .{}, writer);
        } else {
            const found = self.state.writeSettings(&pending.path, writer) catch return "unavailable";
            if (!found) return "not_found";
        }
        return "";
    }
};
