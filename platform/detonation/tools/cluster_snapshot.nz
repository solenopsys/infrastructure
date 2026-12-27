const std = @import("std");
const rpc = @import("quic-transport");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 3 and args.len != 6) return error.Usage;
    const response = try rpc.client.call(allocator, .{
        .address = init.environ_map.get("DETONATION_TEST_ADDRESS") orelse "127.0.0.1",
        .port = try std.fmt.parseInt(u16, args[1], 10),
        .server_name = "localhost",
        .ca_file = args[2],
        .identity = "detonation-test",
        .timeout_ms = 12000,
    }, .{
        .service = if (args.len == 6) args[3] else "cluster",
        .method = if (args.len == 6) args[4] else "snapshot",
        .auth = init.environ_map.get("DETONATION_TEST_TOKEN") orelse return error.MissingToken,
        .body = if (args.len == 6) args[5] else "[]",
    });
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    if (!response.ok()) {
        try stdout.interface.print("{{\"error\":\"{s}\"}}\n", .{response.error_code});
    } else try stdout.interface.writeAll(response.body);
    try stdout.interface.flush();
}
