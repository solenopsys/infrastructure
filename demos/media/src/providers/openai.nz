const std = @import("std");
pub const path = "/v1/realtime/calls";
pub const greeting = "{\"type\":\"response.create\",\"response\":{\"output_modalities\":[\"audio\"]}}";
pub const Config = struct {
    model: []const u8 = "gpt-realtime-2.1",
    voice: []const u8 = "marin",
    instructions: []const u8 = "",
    transcription: []const u8 = "gpt-transcribe",
};
pub const Request = struct { content_type: []const u8, body: []const u8 };
// HTTP credentials stay on the authenticated HTTPS endpoint.
pub fn request(arena: std.mem.Allocator, r: std.Random, config: Config, sdp: []const u8, transfer: bool, dictation: bool) !Request {
    const boundary = try std.fmt.allocPrint(arena, "resonus-{x}", .{r.int(u128)});
    const tools = [_]struct { type: []const u8 = "function", name: []const u8 = "transfer_to_human", description: []const u8 = "Transfer the caller to a human operator." }{.{}};
    const input = .{ .transcription = .{ .model = config.transcription }, .turn_detection = .{ .type = "server_vad" } };
    const json = if (dictation)
        try std.json.Stringify.valueAlloc(arena, .{ .type = "transcription", .audio = .{ .input = input } }, .{})
    else
        try std.json.Stringify.valueAlloc(arena, .{ .type = "realtime", .model = config.model, .instructions = config.instructions, .audio = .{ .input = input, .output = .{ .voice = config.voice } }, .tools = tools[0..@intFromBool(transfer)] }, .{});
    return .{
        .content_type = try std.fmt.allocPrint(arena, "multipart/form-data; boundary={s}", .{boundary}),
        .body = try std.fmt.allocPrint(arena, "--{s}\r\nContent-Disposition: form-data; name=\"sdp\"\r\n\r\n{s}\r\n" ++
            "--{s}\r\nContent-Disposition: form-data; name=\"session\"\r\n\r\n{s}\r\n--{s}--\r\n", .{ boundary, sdp, boundary, json, boundary }),
    };
}
