//! Content-addressed, single-page pipeline profile. The resolver is supplied
//! by the trusted loader: a content hash alone never authorizes native code.
const std = @import("std");
const rt = @import("rutineset.zig");
const ipc = @import("ipc_abi");
const Store = @import("revolution-abi").storage.BlockStore;
pub const Hash = [32]u8;
pub const Page = [4096]u8;
pub const Task = extern struct { program: Hash, input: Hash };
pub const Member = extern struct { code: Hash, config: Hash };
pub const Manifest = extern struct {
    magic: [4]u8 = "RST1".*,
    count: u8,
    reserved: [3]u8 = @splat(0),
    members: [8]Member,
};
pub const Apply = *const fn (*Page, *const Page) void;
pub const Resolver = *const fn (*const Page) anyerror!Apply;
const client = 0xfffe;
const work = 0x7101;
const done = 0x7102;
const Step = struct {
    apply: Apply,
    config: Page,
    next: rt.Endpoint,
    fn handle(ctx: rt.Context, cmd: rt.Message) rt.Error!void {
        const self = ctx.data(Step);
        if (cmd.kind != work or cmd.length != 4096) return error.InvalidConfiguration;
        const data = ctx.block(cmd) orelse return error.AccessDenied;
        self.apply(data[0..4096], &self.config);
        try ctx.send(.{ .target = self.next, .kind = if (self.next == client) done else work, .request_id = cmd.request_id, .block_id = cmd.block_id, .length = cmd.length });
    }
};

pub fn digest(page: *const Page) Hash {
    var h: Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(page, &h, .{});
    return h;
}
pub fn read(store: Store, hash: Hash, data: *Page) !void {
    try store.get(store.context, hash, data);
    if (!std.mem.eql(u8, &hash, &digest(data))) return error.CorruptBlock;
}

/// Keep workspace outside the boot stack. Each execution owns a private
/// Runtime; discarding it on failure cannot leave live endpoints in the caller.
pub const Executor = struct {
    runtime: rt.Runtime,
    steps: [8]Step,
    root: Page,
    code: Page,
    data: Page align(4096),

    pub fn execute(self: *Executor, store: Store, task: Task, resolve: Resolver) !Hash {
        try read(store, task.program, &self.root);
        return self.executeLoaded(store, &self.root, task.input, resolve);
    }
    pub fn executeLoaded(self: *Executor, store: Store, root: *const Page, input: Hash, resolve: Resolver) !Hash {
        const manifest: *const Manifest = @ptrCast(root);
        const n = manifest.count;
        if (!std.mem.eql(u8, &manifest.magic, "RST1") or n == 0 or n > 8 or
            !std.mem.allEqual(u8, &manifest.reserved, 0) or !std.mem.allEqual(u8, root[8 + @as(usize, n) * 64 ..], 0))
            return error.InvalidManifest;
        var routines: [8]rt.Routine = undefined;
        for (manifest.members[0..n], 0..) |*m, i| {
            try read(store, m.code, &self.code);
            const step = &self.steps[i];
            step.apply = try resolve(&self.code);
            try read(store, m.config, &step.config);
            step.next = if (i + 1 == n) client else @intCast(i + 2);
            routines[i] = .{ .endpoint = @intCast(i + 1), .handle = Step.handle, .user_data = step };
        }
        try read(store, input, &self.data);
        const owner = &self.runtime;
        try owner.init(&.{.{ .id = 1, .routines = routines[0..n], .autostart = true }}, .trusted, self);
        if (!ipc.register(&owner.bus, client) or !ipc.registerBlock(&owner.bus, 1, client, &self.data, 4096)) return error.Registration;
        if (!ipc.send(&owner.bus, .{ .source = client, .target = 1, .kind = work, .request_id = 1, .block_id = 1, .length = 4096 })) return error.QueueFull;
        for (0..n + 1) |_| try owner.tick();
        const reply = ipc.receiveReply(&owner.bus, client, n, 1, done) orelse return error.NoResult;
        if (reply.block_id != 1 or !ipc.unregisterBlock(&owner.bus, 1, client)) return error.InvalidResult;
        try owner.stop(1);
        const result = digest(&self.data);
        try store.put(store.context, result, &self.data);
        return result;
    }
};
