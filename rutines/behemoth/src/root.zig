const std = @import("std");
const db = @import("behemoth");
const rt = @import("rutineset");
const orders = @import("orders.zig");
const visible = @import("visible.zig");
pub const ReportOutput = struct { groups: []const db.GroupQuery.Group, total_groups: usize };
pub const Writer = @import("writer.zig").Writer;
pub const fragment = @import("fragment.zig");
pub const Filter = visible.Filter;
pub const nextOrder = orders.next;
pub const nextId = orders.nextId;

pub const control = 60;
pub const sets = [_]rt.SetId{ control, 61, 63 };
pub const Kind = enum(u16) { ready = 0xb00, drain, drained, submit, run, batch, result, give_back, returned, more, fetch, cancel, done, cancelled, failed, not_ready, busy, list_visible, report, report_result, visible_ids, report_all, _ };
pub fn message(kind: Kind, id: u32) rt.Message {
    return .{ .target = control, .kind = @backingInt(kind), .request_id = id };
}

/// Set connection_id to select the trusted filter. Done.aux carries total_count.
pub fn listVisible(id: u32, offset: u32, limit: u32) rt.Message {
    var m = message(.list_visible, id);
    m.status = offset;
    m.aux = limit;
    return m;
}

pub fn visibleIds(id: u32, offset: u32, limit: u32) rt.Message {
    var m = listVisible(id, offset, limit);
    m.kind = @backingInt(Kind.visible_ids);
    return m;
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
    page: ?visible.Page = null,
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
        if (self.page) |page| self.request.aux = if (kind == .done) page.total else 0;
        try send(ctx, self.client, kind, self.request);
        self.release();
    }
    fn release(self: *Job) void {
        if (self.page) |*page| page.deinit();
        self.page = null;
        self.phase = .idle;
        self.snapshot = undefined;
    }
    fn run(self: *Job, ctx: rt.Context) rt.Error!void {
        const service = ctx.data(Service);
        if (service.sequence == std.math.maxInt(u32)) return self.finish(ctx, .failed);
        service.sequence += 1;
        self.request.status = service.sequence;
        if (self.page) |*page| {
            if (page.emitting) {
                const batch = page.emit(&self.buffer);
                self.length = batch.len;
                ctx.registerBlock(self.block, self.buffer[0..self.length]) catch return self.finish(ctx, .failed);
                var result = self.request;
                result.aux = batch.count;
                result.length = batch.len;
                result.block_id = self.block;
                self.phase = .client;
                return send(ctx, self.client, .result, result);
            }
        }
        self.phase = .reading;
        try send(ctx, self.storage(), .run, self.request);
    }
    fn advance(self: *Job, ctx: rt.Context) rt.Error!void {
        if (self.cancelled) return self.finish(ctx, .cancelled);
        if (self.page) |*page| {
            if (!page.emitting) {
                if (!self.cursors[0].done or !self.cursors[1].done) {
                    if (!self.cursors[1 - self.shard].done) self.shard = 1 - self.shard;
                    return self.run(ctx);
                }
                page.prepare();
                if (page.left != 0) return self.run(ctx);
            }
            if (page.left == 0) return self.finish(ctx, .done);
            self.phase = .waiting;
            return send(ctx, self.client, .more, self.request);
        }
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
        ctx.registerBlock(self.block, self.buffer[0..self.length]) catch return self.fail(ctx);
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
        if (self.page) |*page| {
            page.collect(self.shard, data) catch {
                try ctx.unregisterBlock(m.block_id);
                return self.fail(ctx);
            };
            self.phase = .returning;
            return send(ctx, self.storage(), .give_back, m);
        }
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
                if (self.page != null) {
                    try ctx.unregisterBlock(m.block_id);
                    return self.advance(ctx);
                }
                self.phase = .returning;
                try send(ctx, store, .give_back, m);
            },
            .returning => if (here == store and from == (if (self.page != null) store + 1 else control) and kind == .give_back and m.block_id != 0) {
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
    report_client: ?rt.Endpoint = null,
    report_shards: usize = 0,
    report_sources: []const db.Report.Source = &.{},
    aggregate_pool: ?*db.Budget.Pool = null,
    report_pool: ?*db.Budget.Pool = null,
    filters: []const Filter = &.{},
    allow_raw_scan: bool = false,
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
            if (m.kind == @backingInt(Kind.list_visible) or m.kind == @backingInt(Kind.visible_ids)) {
                for (self.filters) |filter| {
                    if (filter.endpoint != m.source or filter.connection_id != m.connection_id) continue;
                    job.page = .{ .ids_only = m.kind == @backingInt(Kind.visible_ids), .allocator = if (self.aggregate_pool) |pool| pool.allocator() else null, .grants = view.kv("access_tags_by_order") catch return send(ctx, m.source, .failed, m), .filter = filter, .skip = m.status, .left = m.aux };
                    break;
                } else return send(ctx, m.source, .failed, m);
            } else {
                if (!self.allow_raw_scan) return send(ctx, m.source, .failed, m);
                if (m.aux != 0) job.remaining = m.aux;
            }
            return job.run(ctx);
        }
        try send(ctx, m.source, .busy, m);
    }
    // A trusted client lends the whole block. aux bounds the JSON prefix in
    // either direction. Always return ownership, even on invalid input.
    fn executeReport(self: *Service, bytes: []u8, used: u32, all: bool) !u32 {
        if (used > bytes.len) return error.InvalidQuery;
        const source = self.catalog.store;
        const alloc = if (self.report_pool) |pool| pool.allocator() else source.allocator;
        var storage = if (source.backing) |backing| db.Store.initBacked(alloc, backing) else db.Store.borrowMemory(source, alloc);
        defer storage.deinit();
        var view = try self.catalog.view(self.scope);
        view.store = &storage;
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const temp = arena.allocator();
        const decoded = try db.Report.decode(temp, bytes[0..used]);
        const plan = try decoded.restrict(temp, self.report_sources);
        const opts = std.json.Stringify.Options{ .emit_strings_as_arrays = true };
        const output = if (all) blk: {
            var result = try plan.runAllWithExchange(view, alloc, self.report_shards);
            defer result.deinit();
            const items = try temp.alloc(ReportOutput, result.items.len);
            for (items, result.items) |*item, r| item.* = .{ .groups = r.groups, .total_groups = r.total_groups };
            break :blk try std.json.Stringify.valueAlloc(temp, items, opts);
        } else blk: {
            var result = try plan.runWithExchange(view, alloc, self.report_shards);
            defer result.deinit();
            break :blk try std.json.Stringify.valueAlloc(temp, ReportOutput{ .groups = result.groups, .total_groups = result.total_groups }, opts);
        };
        if (output.len > bytes.len) return error.BlockTooLarge;
        @memcpy(bytes[0..output.len], output);
        return @intCast(output.len);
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
                job.release();
            }
            return;
        }
        if (here == control and (kind == .report or kind == .report_all)) {
            if (!self.ready()) return send(ctx, m.source, .not_ready, m);
            if (self.report_client != m.source) return send(ctx, m.source, .failed, m);
            const bytes = ctx.block(m) orelse return send(ctx, m.source, .failed, m);
            var reply = m;
            reply.aux = self.executeReport(bytes, m.aux, kind == .report_all) catch return send(ctx, m.source, .failed, m);
            return send(ctx, m.source, .report_result, reply);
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
            .submit, .list_visible, .visible_ids => return self.submit(ctx, m),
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
    _ = visible;
    _ = fragment;
    _ = Writer;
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
