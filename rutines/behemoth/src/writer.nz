const rt = @import("rutineset");
const db = @import("behemoth");
const std = @import("std");

/// Trusted linked writer. request_id is scoped to the endpoint and session.
/// Command bytes are (kind, aux, status). Results use aux low and status high.
pub const Writer = struct {
    catalog: *db.Catalog,
    scope: db.Scope,
    receipts: []const u8,
    apply: *const fn (*db.CatalogTransaction, []const u8) db.Error!u64,

    pub fn handle(ctx: rt.Context, m: rt.Message) rt.Error!void {
        if (m.flags & rt.delivery_error != 0) return;
        const self = ctx.data(Writer);
        var reply = rt.Message{ .target = m.source, .kind = m.kind, .request_id = m.request_id, .connection_id = m.connection_id };
        if (m.block_id != 0 or m.request_id == 0) {
            var invalid = m;
            invalid.target = m.source;
            invalid.kind = 0;
            return ctx.send(invalid);
        }
        var id: [10]u8 = undefined;
        std.mem.writeInt(u16, id[0..2], m.source, .little);
        std.mem.writeInt(u32, id[2..6], m.connection_id, .little);
        std.mem.writeInt(u32, id[6..], m.request_id, .little);
        var cmd: [10]u8 = undefined;
        std.mem.writeInt(u16, cmd[0..2], m.kind, .little);
        std.mem.writeInt(u32, cmd[2..6], m.aux, .little);
        std.mem.writeInt(u32, cmd[6..], m.status, .little);
        const result = db.executeOnce(self.catalog, self.scope, self.receipts, &id, &cmd, self.apply) catch {
            reply.kind = 0;
            return ctx.send(reply);
        };
        reply.aux = @truncate(result);
        reply.status = @intCast(result >> 32);
        try ctx.send(reply);
    }
};

test "empty operation ID fails before the application is called" {
    var runtime: rt.Runtime = .{};
    var writer = Writer{ .catalog = undefined, .scope = undefined, .receipts = "", .apply = undefined };
    const routine = rt.Routine{ .endpoint = 2, .handle = Writer.handle, .user_data = &writer };
    try Writer.handle(.{ .runtime = &runtime, .routine = &routine }, .{ .source = 1, .kind = 1 });
    const reply = runtime.bus.submissions.pop().?;
    try std.testing.expectEqual(0, reply.kind);
    try std.testing.expectEqual(1, reply.target);
}
