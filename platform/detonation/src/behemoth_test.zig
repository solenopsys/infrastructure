const std = @import("std");
const t = std.testing;
const db = @import("behemoth");
const rt = @import("rutineset");
const linked = @import("linked.zig");
const bh = linked.bh;
const scope: db.Scope = .{ .tenant = "test", .module = "shop", .store = "main" };

const Client = struct {
    seen: u64 = 0,
    rows: usize = 0,
    done: usize = 0,
    batches: usize = 0,
    last: bh.Kind = .ready,
    fetch: ?rt.Message = null,
    auto: bool = true,

    fn receive(ctx: rt.Context, m: rt.Message) rt.Error!void {
        const self = ctx.data(Client);
        self.last = @fromBackingInt(m.kind);
        var reply = m;
        reply.target = bh.control;
        switch (self.last) {
            .result => {
                var bytes: []const u8 = ctx.block(m) orelse return error.InvalidConfiguration;
                var n: usize = 0;
                while (bh.nextOrder(&bytes) catch return error.InvalidConfiguration) |row| {
                    if (row.updated_at >= 64 or !std.mem.eql(u8, row.status, "open")) return error.InvalidConfiguration;
                    self.seen |= @as(u64, 1) << @intCast(row.updated_at);
                    self.rows += 1;
                    n += 1;
                }
                if (n == 0 or n > 8 or n != m.aux) return error.InvalidConfiguration;
                self.batches += 1;
                reply.kind = @backingInt(bh.Kind.give_back);
                try ctx.send(reply);
            },
            .more => {
                reply.kind = @backingInt(bh.Kind.fetch);
                self.fetch = reply;
                if (self.auto) try ctx.send(reply);
            },
            .done, .cancelled, .failed => self.done += 1,
            else => {},
        }
    }
};

const Fixture = struct {
    store: db.Store = db.Store.init(t.allocator),
    catalog: db.Catalog = undefined,
    service: bh.Service = undefined,
    state: linked.State = .{},
    runtime: rt.Runtime = undefined,
    clients: [2]Client = .{ .{}, .{} },

    fn init(self: *Fixture) !void {
        self.catalog = try db.Catalog.create(&self.store, null);
        var tx = try self.catalog.begin(scope);
        defer tx.deinit();
        try db.Orders.install(&tx, .{ .split_keys = &.{"m"}, .shards = 2 });
        var rows: [36]db.Orders.Order = undefined;
        var keys: [36][2]u8 = undefined;
        for (&rows, &keys, 0..) |*row, *key, i| {
            key.* = .{ if (i < 18) 'a' else 'm', @intCast(i % 18) };
            row.* = .{ .id = if (i % 18 == 0) key[0..1] else key, .updated_at = i, .status = "open" };
        }
        try db.Orders.putBatch(&tx, &rows);
        _ = try tx.commit();
        self.service = .{ .catalog = &self.catalog, .scope = scope };
        try linked.init(&self.runtime, &self.state, &self.service);
        try self.runtime.install(&.{.{ .id = 80, .autostart = true, .routines = &.{
            .{ .endpoint = 80, .handle = Client.receive, .user_data = &self.clients[0] },
            .{ .endpoint = 81, .handle = Client.receive, .user_data = &self.clients[1] },
        } }});
    }
    fn push(self: *Fixture, source: u16, msg: rt.Message) !void {
        var m = msg;
        m.source = source;
        try t.expect(self.runtime.bus.submissions.push(m));
    }
    fn ticks(self: *Fixture, n: usize) !void {
        for (0..n) |_| try self.runtime.tick();
    }
    fn clear(self: *Fixture) !void {
        for (&self.runtime.bus.blocks) |*b| try t.expect(!b.registered);
    }
};

test "Detonation budget, admission barrier, drain and restart" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try t.expectEqual(13, f.runtime.routine_count);
    try t.expectEqual(16, f.runtime.bus.mailboxes.len);
    try t.expectError(error.InvalidConfiguration, f.runtime.install(&.{.{ .id = 90, .routines = &.{
        .{ .endpoint = 90, .handle = Client.receive }, .{ .endpoint = 91, .handle = Client.receive }, .{ .endpoint = 92, .handle = Client.receive }, .{ .endpoint = 93, .handle = Client.receive },
    } }}));
    try f.push(80, bh.message(.submit, 1));
    try f.ticks(7);
    try t.expectEqual(bh.Kind.not_ready, f.clients[0].last);
    try t.expect(f.service.ready());
    try f.push(80, bh.message(.drain, 2));
    try f.ticks(2);
    try t.expectEqual(bh.Kind.drained, f.clients[0].last);
    try t.expect(!f.service.ready());
    for (bh.sets) |id| try f.runtime.stop(id);
    for (bh.sets) |id| try f.runtime.start(id);
    try f.ticks(5);
    try t.expect(f.service.ready());
}

test "two branches share one root while another client finishes a short scan" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    try f.push(80, bh.message(.submit, 1));
    try f.ticks(5);
    try t.expectEqual(8, f.clients[0].rows);
    var tx = try f.catalog.begin(scope);
    defer tx.deinit();
    try db.Orders.putBatch(&tx, &.{ .{ .id = "m", .updated_at = 52, .status = "open" }, .{ .id = "0", .updated_at = 53, .status = "open" } });
    _ = try tx.commit();
    var short = bh.message(.submit, 1);
    short.aux = 1;
    try f.push(81, short);
    try f.ticks(15);
    try t.expectEqual(1, f.clients[1].done);
    try t.expectEqual(@as(u64, 1) << 53, f.clients[1].seen);
    try t.expectEqual(0, f.clients[0].done);
    try f.ticks(100);
    try t.expectEqual(1, f.clients[0].done);
    try t.expectEqual(36, f.clients[0].rows);
    try t.expectEqual((@as(u64, 1) << 36) - 1, f.clients[0].seen);
    try f.clear();
}

test "queue pressure, ownership, duplicate requests, stale fetch and cancellation" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    const c = &f.clients[0];
    c.auto = false;
    const submit = bh.message(.submit, 2);
    while (f.runtime.bus.submissions.hasRoom()) try f.push(80, submit);
    try t.expect(!f.runtime.bus.submissions.push(submit));
    try f.ticks(2);
    try t.expectError(error.Busy, f.runtime.stop(bh.sets[1]));
    var owners: [5]u16 = @splat(0);
    var changes: usize = 0;
    for (0..30) |_| {
        for (&f.runtime.bus.blocks) |*block| {
            if (!block.registered) continue;
            if (changes == 0 or owners[changes - 1] != block.owner) {
                try t.expect(changes < owners.len);
                owners[changes] = block.owner;
                changes += 1;
            }
        }
        try f.ticks(1);
    }
    // Storage unregisters on receipt, in the same tick as the last transfer.
    try t.expectEqualSlices(u16, &.{ 61, 62, 60, 80, 60 }, &owners);
    try t.expectEqual(0, f.runtime.bus.rejected);
    try f.clear();
    try t.expectEqual(1, c.batches);
    const fetch = c.fetch.?;
    try f.push(80, fetch);
    try f.push(80, fetch);
    try f.ticks(12);
    try t.expectEqual(2, c.batches);
    try f.push(80, fetch);
    try f.push(80, bh.message(.cancel, 2));
    try f.ticks(5);
    try t.expectEqual(bh.Kind.cancelled, c.last);
    try f.push(80, submit);
    try f.push(61, bh.message(.returned, 2));
    try f.ticks(15);
    try t.expectEqual(1, c.done);
    try t.expectEqual(2, c.batches);
    try f.clear();
}

test "a full client inbox defers the result and drain waits for return" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    var submit = bh.message(.submit, 1);
    submit.aux = 1;
    try f.push(80, submit);
    try f.ticks(4);
    for (&f.runtime.bus.mailboxes) |*box| {
        if (box.program_id != 80) continue;
        while (box.inbox.push(.{ .source = 81, .target = 80, .kind = 0xffff })) {}
    }
    try f.push(81, bh.message(.drain, 2));
    try f.ticks(1);
    try t.expectEqual(0, f.clients[0].rows);
    try t.expectError(error.Busy, f.runtime.stop(bh.control));
    try f.ticks(2);
    try t.expectEqual(bh.Kind.busy, f.clients[1].last);
    try f.ticks(25);
    try t.expectEqual(1, f.clients[0].rows);
    try t.expectEqual(1, f.clients[0].done);
    try f.clear();
    try f.push(81, bh.message(.drain, 3));
    try f.ticks(2);
    try t.expectEqual(bh.Kind.drained, f.clients[1].last);
}

test "a lost result destination leaves no registered block" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    try f.push(80, bh.message(.submit, 1));
    try f.ticks(2);
    try f.runtime.stop(80);
    try f.ticks(10);
    try f.clear();
    try f.runtime.start(80);
    try f.push(80, bh.message(.drain, 2));
    try f.ticks(2);
    try t.expectEqual(bh.Kind.drained, f.clients[0].last);
}
