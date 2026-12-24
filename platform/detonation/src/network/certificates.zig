//! One trusted zRun certificate transaction per Gate. ACME waits yield to the
//! Revolution event loop so port 80 can answer while authorization is pending.
const std = @import("std");
const zrun = @import("zrun");
const contour = @import("membrane-contour");

pub const request_bit: u32 = 1 << 30;
const prefix = "/.well-known/acme-challenge/";
const Action = struct {
    service: []const u8 = "",
    method: []const u8 = "",
    payload: std.json.Value = .null,
    state: std.json.Value = .null,
    delay: u32 = 0,
    reply: ?std.json.Value = null,
    @"error": ?[]const u8 = null,
};

pub const Workflow = struct {
    phase: enum { idle, ready, queued, waiting, issued, failed } = .idle,
    id: u32 = request_bit,
    due: u64 = 0,
    input: [32768]u8 = undefined,
    input_len: usize = 0,
    output: [32768]u8 = undefined,
    scratch: [2 * 1024 * 1024]u8 align(16) = undefined,
    frame: [contour.max_frame_size]u8 = undefined,
    frame_len: usize = 0,
    token: [256]u8 = undefined,
    token_len: usize = 0,
    authorization: [1024]u8 = undefined,
    authorization_len: usize = 0,

    pub fn begin(self: *Workflow, request: []const u8) !void {
        switch (self.phase) {
            .idle, .issued, .failed => {},
            else => return error.Busy,
        }
        if (request.len > self.input.len) return error.RequestTooLarge;
        @memcpy(self.input[0..request.len], request);
        self.input_len = request.len;
        self.phase = .ready;
        self.due = 0;
    }

    pub fn lookup(self: *const Workflow, path: []const u8) ?[]const u8 {
        if (self.token_len == 0 or !std.mem.startsWith(u8, path, prefix)) return null;
        if (!std.mem.eql(u8, path[prefix.len..], self.token[0..self.token_len])) return null;
        return self.authorization[0..self.authorization_len];
    }

    fn publish(self: *Workflow, payload: std.json.Value) !void {
        if (payload != .object) return error.InvalidChallenge;
        const token = payload.object.get("token") orelse return error.InvalidChallenge;
        const auth = payload.object.get("keyAuthorization") orelse return error.InvalidChallenge;
        if (token != .string or auth != .string or token.string.len == 0 or token.string.len > self.token.len or
            auth.string.len > self.authorization.len or auth.string.len <= token.string.len + 1 or
            !std.mem.startsWith(u8, auth.string, token.string) or auth.string[token.string.len] != '.') return error.InvalidChallenge;
        for (auth.string, 0..) |byte, i| {
            if (i != token.string.len and !std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return error.InvalidChallenge;
        }
        self.token_len = token.string.len;
        self.authorization_len = auth.string.len;
        @memcpy(self.token[0..self.token_len], token.string);
        @memcpy(self.authorization[0..self.authorization_len], auth.string);
    }

    fn finish(self: *Workflow, ok: bool) void {
        self.token_len = 0;
        self.phase = if (ok) .issued else .failed;
    }

    pub fn tick(self: *Workflow, now_ms: u64) !void {
        if (self.phase == .waiting or self.phase == .queued) {
            const timeout = if (self.phase == .queued) self.due + 30_000 else self.due;
            if (now_ms >= timeout) self.finish(false);
            return;
        }
        if (self.phase != .ready) return;
        errdefer self.finish(false);
        var fixed = std.heap.FixedBufferAllocator.init(&self.scratch);
        const allocator = fixed.allocator();
        const program = try zrun.artifact.load(allocator, @embedFile("certificates.zbc"));
        var writer = std.Io.Writer.fixed(&self.output);
        var diagnostics: [128]u8 = undefined;
        var errors = std.Io.Writer.Discarding.init(&diagnostics);
        var budget: usize = 250_000;
        if (try zrun.execution.executeWithOptions(allocator, program, &writer, &errors.writer, .{
            .host_json = self.input[0..self.input_len],
            .instruction_budget = &budget,
        })) return error.ScriptFailed;
        const action = try std.json.parseFromSliceLeaky(Action, allocator, writer.buffered(), .{});
        if (action.@"error" != null or action.reply != null) {
            self.finish(action.@"error" == null);
            return;
        }
        var next = std.Io.Writer.fixed(&self.input);
        try next.writeAll("{\"state\":");
        try std.json.Stringify.value(action.state, .{}, &next);
        self.input_len = next.end;
        if (std.mem.eql(u8, action.service, "gate")) {
            if (std.mem.eql(u8, action.method, "challenge.publish")) {
                try self.publish(action.payload);
            } else if (std.mem.eql(u8, action.method, "challenge.remove")) {
                self.token_len = 0;
            } else return error.InvalidOperation;
            try next.writeByte('}');
            self.input_len = next.end;
            return;
        }
        if (!std.mem.eql(u8, action.service, "acme") and !std.mem.eql(u8, action.service, "certificates")) return error.InvalidService;
        var payload: [contour.max_payload_size]u8 = undefined;
        var call = std.Io.Writer.fixed(&payload);
        try call.print("{s}.{s}\x00", .{ action.service, action.method });
        try std.json.Stringify.value(action.payload, .{}, &call);
        self.id = request_bit | ((self.id +% 1) & (request_bit - 1));
        self.frame_len = try contour.encodeFrame(.{ .kind = .service_call, .req_id = self.id }, call.buffered(), &self.frame);
        self.due = now_ms + action.delay;
        self.phase = .queued;
    }

    pub fn outbound(self: *Workflow, now_ms: u64) ?[]const u8 {
        if (self.phase != .queued or now_ms < self.due) return null;
        self.phase = .waiting;
        self.due = now_ms + 30_000;
        return self.frame[0..self.frame_len];
    }

    pub fn receive(self: *Workflow, reply: contour.DecodedFrame) void {
        if (self.phase != .waiting or reply.frame.req_id != self.id) return;
        if (reply.frame.kind != .reply or reply.frame.status != .ok) return self.finish(false);
        var fixed = std.heap.FixedBufferAllocator.init(&self.scratch);
        const result = std.json.parseFromSliceLeaky(std.json.Value, fixed.allocator(), reply.payload, .{}) catch return self.finish(false);
        if (result != .object) return self.finish(false);
        var next = std.Io.Writer.fixed(&self.input);
        next.end = self.input_len;
        next.writeAll(",\"result\":") catch return self.finish(false);
        std.json.Stringify.value(result, .{}, &next) catch return self.finish(false);
        next.writeByte('}') catch return self.finish(false);
        self.input_len = next.end;
        self.phase = .ready;
    }
};

fn respond(workflow: *Workflow, now: u64, expected: []const u8, result: []const u8) !void {
    try workflow.tick(now);
    const bytes = workflow.outbound(now) orelse return error.ExpectedRequest;
    const request = (try contour.decodeFrame(bytes)).?;
    try std.testing.expectEqualStrings(expected, std.mem.sliceTo(request.payload, 0));
    workflow.receive(.{ .frame = .{ .req_id = request.frame.req_id }, .payload = result, .consumed = 0 });
}

test "zRun Gate issuance, challenge cleanup and delayed ACME polling" {
    const workflow = try std.testing.allocator.create(Workflow);
    defer std.testing.allocator.destroy(workflow);
    workflow.* = .{};
    const challenge_path = prefix ++ "abc";
    for ([_]bool{ true, false }) |success| {
        try workflow.begin(
            \\{"domains":["Site.example.","site.example"],"email":"admin@example.org"}
        );
        try respond(workflow, 0, "acme.directory",
            \\{"newOrder":"order"}
        );
        try respond(workflow, 0, "acme.account.ensure",
            \\{"keyId":"key"}
        );
        try respond(workflow, 0, "acme.order.create",
            \\{"url":"order","finalizeUrl":"finalize","authorizations":[{"url":"auth","challenges":[{"type":"http-01","token":"abc","keyAuthorization":"abc.def","url":"challenge"}]}]}
        );
        try workflow.tick(0);
        try std.testing.expectEqualStrings("abc.def", workflow.lookup(challenge_path).?);
        try std.testing.expect(workflow.lookup(challenge_path ++ "x") == null);
        try respond(workflow, 0, "acme.challenge.respond", "{}");
        try workflow.tick(0);
        try std.testing.expect(workflow.outbound(1999) == null);
        try respond(workflow, 2000, "acme.authorization.poll", if (success) "{\"status\":\"valid\"}" else "{\"status\":\"invalid\"}");
        try workflow.tick(2000);
        try std.testing.expect(workflow.lookup(challenge_path) == null);
        if (!success) {
            try workflow.tick(2000);
            try std.testing.expect(workflow.phase == .failed);
            continue;
        }
        try respond(workflow, 2000, "certificates.key.generateAndCreateCsr",
            \\{"keyHandle":"opaque","csr":"csr"}
        );
        try respond(workflow, 2000, "acme.order.finalize", "{}");
        try workflow.tick(2000);
        try respond(workflow, 4000, "acme.order.poll",
            \\{"status":"valid","certificateUrl":"download"}
        );
        try respond(workflow, 4000, "acme.certificate.download",
            \\{"certificate":"chain"}
        );
        try respond(workflow, 4000, "certificates.install",
            \\{"installed":true}
        );
        try workflow.tick(4000);
        try std.testing.expect(workflow.phase == .issued);
    }
}

test "Gate rejects invalid HTTP-01 challenges and clears tokens on provider timeout" {
    const workflow = try std.testing.allocator.create(Workflow);
    defer std.testing.allocator.destroy(workflow);
    workflow.* = .{};
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const invalid = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(),
        \\{"token":"../secret","keyAuthorization":"../secret.test"}
    , .{});
    try std.testing.expectError(error.InvalidChallenge, workflow.publish(invalid));
    const challenge = try std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(),
        \\{"token":"abc","keyAuthorization":"abc.def"}
    , .{});
    try workflow.publish(challenge);
    workflow.phase = .waiting;
    workflow.due = 30000;
    try workflow.tick(29999);
    try std.testing.expect(workflow.lookup(prefix ++ "abc") != null);
    try workflow.tick(30000);
    try std.testing.expect(workflow.phase == .failed);
    try std.testing.expect(workflow.lookup(prefix ++ "abc") == null);
}
