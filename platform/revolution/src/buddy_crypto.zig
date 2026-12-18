//! In-place transform for a Buddy buffer transferred to a Revolution routine.
//! The Owner authorizes a single transfer. IPC carries no key or tag.
const std = @import("std");
const rt = @import("rutineset.zig");
const ipc = @import("ipc_abi");
const sec = rt.security;

pub const transform: u16 = 0x30d;
pub const complete: u16 = 0x30e;

pub const Job = struct {
    source: rt.Endpoint,
    block: ipc.BlockId,
    request: u32,
    length: u32,
    protection: *const sec.Protection,
    /// Optional write policy. Reads always use the authenticated block metadata.
    write_algorithm: ?sec.Algorithm = null,
    operation: union(enum) {
        encrypt: [12]u8, // fresh Owner-supplied nonce
        decrypt: sec.BlockTag,
    },
};

pub const Service = struct {
    pending: ?Job = null,
    result: ?sec.BlockTag = null,

    pub fn routine(self: *Service, endpoint: rt.Endpoint) rt.Routine {
        return .{ .endpoint = endpoint, .handle = handle, .user_data = self };
    }

    pub fn prepare(self: *Service, job: Job) !void {
        if (self.pending != null) return error.Busy;
        self.result = null;
        self.pending = job;
    }

    fn process(self: *Service, ctx: rt.Context, msg: rt.Message) !void {
        const job = self.pending orelse return error.Denied;
        if (msg.kind != transform or msg.source != job.source or msg.block_id != job.block or
            msg.request_id != job.request or msg.offset != 0 or msg.length != job.length) return error.Denied;
        self.pending = null;
        const bytes = ctx.block(msg) orelse return error.InvalidBlock;
        switch (job.operation) {
            .encrypt => |nonce| self.result = try job.protection.encryptWith(job.write_algorithm orelse sec.driver.preferred(), bytes, nonce),
            .decrypt => |auth| try job.protection.decryptBlock(bytes, auth),
        }
    }

    fn handle(ctx: rt.Context, msg: rt.Message) rt.Error!void {
        const self = ctx.data(Service);
        const status: u32 = if (self.process(ctx, msg)) |_| 0 else |_| 1;
        try ctx.send(.{ .target = msg.source, .kind = complete, .request_id = msg.request_id, .block_id = msg.block_id, .offset = msg.offset, .length = msg.length, .status = status });
    }
};

test "Owner authorizes one transform per transfer and the buffer returns to the sender" {
    const t = std.testing;
    var service = Service{};
    var owner: rt.Runtime = undefined;
    try owner.init(&.{.{ .id = 1, .routines = &.{service.routine(3)}, .autostart = true }}, .trusted, &service);
    try t.expect(ipc.register(&owner.bus, 2));
    var block: [4096]u8 = @splat(72);
    try t.expect(ipc.registerBlock(&owner.bus, 1, 2, &block, block.len));
    const protection = sec.Protection{ .mode = .cluster, .resource = sec.hash("group"), .epoch = 1, .key = sec.hash("key") };
    var job = Job{ .source = 2, .block = 1, .request = 7, .length = block.len, .protection = &protection, .operation = .{ .encrypt = @splat(4) } };
    try service.prepare(job);
    for ([_]u32{ 6, 7, 7, 8 }, 0..) |id, i| {
        if (i == 3) {
            job.request = id;
            job.operation = .{ .decrypt = service.result.? };
            try service.prepare(job);
        }
        try t.expect(ipc.send(&owner.bus, .{ .source = 2, .target = 3, .kind = transform, .request_id = id, .block_id = 1, .length = block.len }));
        try owner.tick();
        try owner.tick();
        const reply = ipc.receiveReply(&owner.bus, 2, 3, id, complete) orelse return error.NoReply;
        try t.expectEqual(i == 1 or i == 3, reply.status == 0);
        try t.expect(ipc.getBlock(&owner.bus, 1, 2, 0, block.len) != null);
        try t.expectEqual(i == 0 or i == 3, std.mem.allEqual(u8, &block, 72));
    }
}
