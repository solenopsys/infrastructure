const std = @import("std");
const db = @import("behemoth");
const rt = @import("rutineset");
const orders = @import("orders.zig");
pub const nextOrder = orders.next;

pub const control = 60;
pub const sets = [_]rt.SetId{ control, 61, 63 };
pub const Kind = enum(u16) { ready = 0xb00, drain, drained, submit, run, batch, result, give_back, returned, more, fetch, cancel, done, cancelled, failed, not_ready, busy, _ };
pub fn message(kind: Kind, id: u32) rt.Message {
    return .{ .target = control, .kind = @backingInt(kind), .request_id = id };
}

fn send(ctx: rt.Context, target: rt.Endpoint, kind: Kind, m: rt.Message) rt.Error!void {
    var out = m;
    out.target = target;
    out.kind = @backingInt(kind);
    try ctx.send(out);
}

const Phase = enum { idle, reading, computing, forwarding, client, returning, acknowledging, waiting };
const Job = struct {
    phase: Phase = .idle,
    client: rt.Endpoint = 0,
    request: rt.Message = .{},
    snapshot: db.KV = undefined,
    cursors: [2]orders.Cursor = .{ .{}, .{} },
    shard: u1 = 0,
    remaining: usize = std.math.maxInt(usize),
    cancelled: bool = false,
    buffer: [orders.capacity]u8 = undefined,
    length: u32 = 0,
    count: u32 = 0,
    block: u32 = 0,

    fn storage(self: *const Job) rt.Endpoint {
        return sets[1 + @as(usize, self.shard)];
    }
    fn finish(self: *Job, ctx: rt.Context, kind: Kind) rt.Error!void {
        try send(ctx, self.client, kind, self.request);
        self.phase = .idle;
        self.snapshot = undefined;
    }
    fn run(self: *Job, ctx: rt.Context) rt.Error!void {
        const service = ctx.data(Service);
        if (service.sequence == std.math.maxInt(u32)) return self.finish(ctx, .failed);
        service.sequence += 1;
        self.request.status = service.sequence;
        self.phase = .reading;
        try send(ctx, self.storage(), .run, self.request);
    }
    fn advance(self: *Job, ctx: rt.Context) rt.Error!void {
        if (self.cancelled) return self.finish(ctx, .cancelled);
        self.remaining -= self.count;
        if (self.remaining == 0 or (self.cursors[0].done and self.cursors[1].done)) return self.finish(ctx, .done);
        if (!self.cursors[1 - self.shard].done) self.shard = 1 - self.shard;
        if (self.count == 0) return self.run(ctx);
        self.phase = .waiting;
        try send(ctx, self.client, .more, self.request);
    }
    fn read(self: *Job, ctx: rt.Context) rt.Error!void {
        const len = self.cursors[self.shard].read(self.snapshot, self.shard, self.remaining, &self.buffer) catch return self.fail(ctx);
        if (len == 0) {
            self.count = 0;
            self.phase = .acknowledging;
            return send(ctx, control, .returned, self.request);
        }
        self.length = @intCast(len);
        ctx.registerBlock(self.block, &self.buffer) catch return self.fail(ctx);
        var batch = self.request;
        batch.length = self.length;
        batch.block_id = self.block;
        self.phase = .computing;
        try send(ctx, self.storage() + 1, .batch, batch);
    }
    fn fail(self: *Job, ctx: rt.Context) rt.Error!void {
        self.phase = .acknowledging;
        try send(ctx, control, .failed, self.request);
    }
    fn compute(self: *Job, ctx: rt.Context, m: rt.Message) rt.Error!void {
        var data: []const u8 = ctx.block(m) orelse return error.InvalidConfiguration;
        var result = m;
        result.aux = 0;
        while (orders.next(&data) catch {
            try ctx.unregisterBlock(m.block_id);
            return self.fail(ctx);
        }) |_| result.aux += 1;
        self.phase = .forwarding;
        try send(ctx, control, .batch, result);
    }
    fn handle(self: *Job, ctx: rt.Context, m: rt.Message, kind: Kind) rt.Error!void {
        const here = ctx.routine.endpoint;
        const from = m.source;
        const store = self.storage();
        if (here == control and from == self.client and kind == .cancel and m.block_id == 0) {
            self.cancelled = true;
            if (self.phase == .waiting) try self.finish(ctx, .cancelled);
            return;
        }
        if (m.status != self.request.status) return;
        if (m.block_id != 0 and (m.block_id != self.block or m.offset != 0 or m.length != self.length or ctx.block(m) == null)) return;
        switch (self.phase) {
            .reading => if (here == store and from == control and kind == .run and m.block_id == 0) try self.read(ctx),
            .computing => if (here == store + 1 and from == store and kind == .batch and m.block_id != 0) try self.compute(ctx, m),
            .forwarding => if (here == control and from == store + 1 and kind == .batch and m.block_id != 0) {
                self.count = m.aux;
                if (self.cancelled) {
                    self.phase = .returning;
                    try send(ctx, store, .give_back, m);
                } else {
                    self.phase = .client;
                    try send(ctx, self.client, .result, m);
                }
            },
            .client => if (here == control and from == self.client and kind == .give_back and m.block_id != 0) {
                self.phase = .returning;
                try send(ctx, store, .give_back, m);
            },
            .returning => if (here == store and from == control and kind == .give_back and m.block_id != 0) {
                try ctx.unregisterBlock(m.block_id);
                self.phase = .acknowledging;
                try send(ctx, control, .returned, self.request);
            },
            .acknowledging => if (here == control and m.block_id == 0) {
                if (from == store and kind == .returned) try self.advance(ctx);
                if ((from == store or from == store + 1) and kind == .failed) try self.finish(ctx, .failed);
            },
            .waiting => if (here == control and from == self.client and kind == .fetch and m.block_id == 0) {
                try self.run(ctx);
            },
            .idle => {},
        }
    }
};

/// Trusted linked sets share a stable local job pool. The bus only carries descriptors.
/// Submit.aux caps raw rows (zero scans all). Request IDs increase per client.
/// Return the original Result descriptor, then echo More.status on Fetch.
pub const Service = struct {
    catalog: *db.Catalog,
    scope: db.Scope,
    jobs: [2]Job = .{ .{}, .{} },
    sequence: u32 = 0,
    ready_mask: u4 = 0,
    draining: bool = false,
    clients: [16]struct { endpoint: rt.Endpoint = 0, last: u32 = 0 } = @splat(.{}),

    pub fn install(self: *Service, runtime: *rt.Runtime) rt.Error!void {
        var members: [5]rt.Routine = undefined;
        for (&members, 0..) |*member, i| member.* = .{ .endpoint = control + @as(u16, @intCast(i)), .handle = handle, .notify_start = true, .user_data = self };
        try runtime.install(&.{
            .{ .id = sets[0], .autostart = true, .routines = members[0..1] },
            .{ .id = sets[1], .autostart = true, .routines = members[1..3] },
            .{ .id = sets[2], .autostart = true, .routines = members[3..5] },
        });
    }
    pub fn ready(self: *const Service) bool {
        return self.ready_mask == 15 and !self.draining;
    }
    fn submit(self: *Service, ctx: rt.Context, m: rt.Message) rt.Error!void {
        if (!self.ready()) return send(ctx, m.source, .not_ready, m);
        for (&self.clients) |*client| {
            if (client.endpoint != 0 and client.endpoint != m.source) continue;
            if (m.request_id <= client.last) return;
            client.* = .{ .endpoint = m.source, .last = m.request_id };
            break;
        } else return send(ctx, m.source, .busy, m);
        for (&self.jobs, 0..) |*job, index| {
            if (job.phase != .idle) continue;
            const view = self.catalog.view(self.scope) catch return send(ctx, m.source, .failed, m);
            const table = view.kv("orders") catch return send(ctx, m.source, .failed, m);
            job.* = .{ .client = m.source, .request = m, .snapshot = table, .block = 0xb0000001 + @as(u32, @intCast(index)) };
            if (m.aux != 0) job.remaining = m.aux;
            return job.run(ctx);
        }
        try send(ctx, m.source, .busy, m);
    }
    fn handle(ctx: rt.Context, m: rt.Message) rt.Error!void {
        const self = ctx.data(Service);
        const here = ctx.routine.endpoint;
        if (m.kind == rt.started and m.source == 0) {
            if (here != control) return ctx.send(message(.ready, 0));
            self.ready_mask = 0;
            self.draining = false;
            return;
        }
        const kind: Kind = @fromBackingInt(@intCast(m.kind));
        if (m.flags & rt.delivery_error != 0) {
            // The bus keeps ownership with the sender when a destination disappears.
            if (here != control or (kind != .result and kind != .more)) return;
            for (&self.jobs) |*job| {
                if (job.client != m.source or job.request.request_id != m.request_id or job.request.connection_id != m.connection_id) continue;
                if (kind == .result and job.phase == .client and job.block == m.block_id and ctx.block(m) != null) {
                    try ctx.unregisterBlock(m.block_id);
                } else if (kind != .more or job.phase != .waiting) continue;
                job.phase = .idle;
                job.snapshot = undefined;
            }
            return;
        }
        if (here == control and m.block_id == 0) switch (kind) {
            .ready => {
                if (m.source > control and m.source <= control + 4) self.ready_mask |= @as(u4, 1) << @intCast(m.source - control - 1);
                return;
            },
            .drain => {
                self.draining = true;
                for (&self.jobs) |*job| if (job.phase != .idle) return send(ctx, m.source, .busy, m);
                return send(ctx, m.source, .drained, m);
            },
            .submit => return self.submit(ctx, m),
            else => {},
        };
        for (&self.jobs) |*job| {
            if (job.phase == .idle or job.request.request_id != m.request_id or job.request.connection_id != m.connection_id) continue;
            try job.handle(ctx, m, kind);
        }
    }
};

test "ready requires four distinct members and admission closes on drain" {
    var s = Service{ .catalog = undefined, .scope = undefined };
    s.ready_mask = 7;
    try std.testing.expect(!s.ready());
    s.ready_mask = 15;
    try std.testing.expect(s.ready());
    s.draining = true;
    try std.testing.expect(!s.ready());
}
test {
    _ = orders;
}

test "waiting job rejects old credits and cancellation from a different endpoint" {
    var job = Job{ .phase = .waiting, .client = 80, .request = message(.submit, 7) };
    job.request.status = 42;
    const member = rt.Routine{ .endpoint = control, .handle = Service.handle };
    const ctx = rt.Context{ .routine = &member };
    var m = message(.fetch, 7);
    m.source = 80;
    m.status = 41;
    try job.handle(ctx, m, .fetch);
    m.source = 81;
    m.status = 42;
    try job.handle(ctx, m, .cancel);
    try std.testing.expect(!job.cancelled);
    try std.testing.expectEqual(Phase.waiting, job.phase);
}
