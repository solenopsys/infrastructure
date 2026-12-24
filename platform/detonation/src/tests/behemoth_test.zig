const std = @import("std");
const t = std.testing;
const db = @import("behemoth");
const rt = @import("rutineset");
const linked = @import("../linked.zig");
const bh = linked.bh;
const scope: db.Scope = .{ .tenant = "test", .module = "shop", .store = "main" };

const Client = struct {
    expected: ?[]const db.Orders.Order = null,
    total: u32 = 0,
    seen: u64 = 0,
    rows: usize = 0,
    done: usize = 0,
    batches: usize = 0,
    last: bh.Kind = .ready,
    fetch: ?rt.Message = null,
    auto: bool = true,
    ids_only: bool = false,

    fn receive(ctx: rt.Context, m: rt.Message) rt.Error!void {
        const self = ctx.data(Client);
        self.last = @fromBackingInt(m.kind);
        var reply = m;
        reply.target = bh.control;
        switch (self.last) {
            .report_result => self.total = m.aux,
            .result => {
                var bytes: []const u8 = ctx.block(m) orelse return error.InvalidConfiguration;
                var n: usize = 0;
                if (self.ids_only) {
                    const items = self.expected orelse return error.InvalidConfiguration;
                    while (bh.nextId(&bytes) catch return error.InvalidConfiguration) |id| {
                        if (self.rows >= items.len or !std.mem.eql(u8, id, items[self.rows].id)) return error.InvalidConfiguration;
                        self.rows += 1;
                        n += 1;
                    }
                }
                while (bh.nextOrder(&bytes) catch return error.InvalidConfiguration) |row| {
                    if (self.expected) |items| {
                        if (self.rows >= items.len) return error.InvalidConfiguration;
                        const want = items[self.rows];
                        if (want.updated_at != row.updated_at or !std.mem.eql(u8, want.id, row.id) or !std.mem.eql(u8, want.status, row.status)) return error.InvalidConfiguration;
                    } else if (row.updated_at >= 64 or !std.mem.eql(u8, row.status, "open")) return error.InvalidConfiguration;
                    if (self.expected == null) self.seen |= @as(u64, 1) << @intCast(row.updated_at);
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
            .done => {
                self.total = m.aux;
                self.done += 1;
            },
            .cancelled, .failed => self.done += 1,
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
        self.service = .{ .catalog = &self.catalog, .scope = scope, .allow_raw_scan = true };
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

fn checkPage(f: *Fixture, request: u32, filter: bh.Filter, offset: u32, limit: u32, revoke: bool) !void {
    try checkProjection(f, request, filter, offset, limit, revoke, false);
}
fn checkProjection(f: *Fixture, request: u32, filter: bh.Filter, offset: u32, limit: u32, revoke: bool, ids_only: bool) !void {
    var direct = try db.Orders.listVisible(try f.catalog.view(scope), t.allocator, .{
        .tags = filter.tags,
        .status = filter.status,
        .offset = offset,
        .limit = limit,
    });
    defer direct.deinit();
    const c = &f.clients[0];
    c.* = .{ .expected = direct.items, .ids_only = ids_only };
    defer c.expected = null;
    const filters = [_]bh.Filter{filter};
    f.service.filters = &filters;
    defer f.service.filters = &.{};
    var request_msg = if (ids_only) bh.visibleIds(request, offset, limit) else bh.listVisible(request, offset, limit);
    request_msg.connection_id = filter.connection_id;
    try f.push(80, request_msg);
    try f.ticks(2);
    if (revoke) {
        var tx = try f.catalog.begin(scope);
        defer tx.deinit();
        try db.Orders.revokeBatch(&tx, &.{.{ .order_id = "z", .tag = "team" }});
        _ = try tx.commit();
    }
    try f.ticks(180);
    try t.expectEqual(bh.Kind.done, c.last);
    try t.expectEqual(1, c.done);
    try t.expectEqual(direct.total_count, c.total);
    try t.expectEqual(direct.items.len, c.rows);
    try f.clear();
}

test "01 Orders: visibility, duplicate grants, ties, empty pages and pinned tag index" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    f.service.allow_raw_scan = false;
    var tx = try f.catalog.begin(scope);
    defer tx.deinit();
    try db.Orders.putBatch(&tx, &.{
        .{ .id = "b", .updated_at = 30, .status = "open" },
        .{ .id = "z", .updated_at = 30, .status = "open" },
        .{ .id = "private", .updated_at = 99, .status = "open" },
        .{ .id = "closed", .updated_at = 40, .status = "closed" },
    });
    try db.Orders.grantBatch(&tx, &.{
        .{ .order_id = "b", .tag = "team" },
        .{ .order_id = "b", .tag = "me" },
        .{ .order_id = "z", .tag = "team" },
        .{ .order_id = "closed", .tag = "me" },
        .{ .order_id = "private", .tag = "other" },
    });
    _ = try tx.commit();
    const filter = bh.Filter{ .endpoint = 80, .connection_id = 9, .tags = &.{ "team", "me", "me" }, .status = "open" };
    for (0..3) |i| {
        try checkPage(&f, @intCast(i + 1), filter, @intCast(i), 1, false);
        try t.expectEqual(2, f.clients[0].total);
        try t.expectEqual(@as(usize, if (i < 2) 1 else 0), f.clients[0].rows);
    }
    try checkPage(&f, 4, filter, 0, 0, false);
    try t.expectEqual(2, f.clients[0].total);
    try checkPage(&f, 5, .{ .endpoint = 80, .tags = &.{} }, 0, 2, false);
    try t.expectEqual(0, f.clients[0].total);
    try checkPage(&f, 6, filter, 0, 50, true);
    try t.expectEqual(2, f.clients[0].total);
    try checkPage(&f, 7, filter, 0, 50, false);
    try t.expectEqual(1, f.clients[0].total);
    try checkProjection(&f, 8, filter, 0, 50, false, true);
    try t.expectEqual(1, f.clients[0].rows);
    try f.push(80, bh.message(.submit, 9));
    try f.ticks(3);
    try t.expectEqual(bh.Kind.failed, f.clients[0].last);
    f.service.filters = &.{filter};
    try f.push(80, bh.listVisible(10, 0, 50));
    try f.ticks(3);
    try t.expectEqual(bh.Kind.failed, f.clients[0].last);
    try f.clear();
}

test "global top window spans both shards and multiple Fetch credits" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    var tx = try f.catalog.begin(scope);
    defer tx.deinit();
    var grants: [36]db.Orders.Grant = undefined;
    var keys: [36][2]u8 = undefined;
    for (&grants, &keys, 0..) |*grant, *key, i| {
        key.* = .{ if (i < 18) 'a' else 'm', @intCast(i % 18) };
        grant.* = .{ .order_id = if (i % 18 == 0) key[0..1] else key, .tag = "all" };
    }
    try db.Orders.grantBatch(&tx, &grants);
    _ = try tx.commit();
    const filter = bh.Filter{ .endpoint = 80, .tags = &.{"all"} };
    try checkPage(&f, 1, filter, 3, 10, false);
    try t.expectEqual(2, f.clients[0].batches);
    try checkPage(&f, 2, filter, 14, 18, false);
    try t.expectEqual(3, f.clients[0].batches);
    try t.expectEqual(36, f.clients[0].total);
    try checkProjection(&f, 3, filter, 14, 18, false, true);
    try t.expectEqual(3, f.clients[0].batches);
    try t.expectEqual(36, f.clients[0].total);
}

test "R5 cancel during compute and output, drain, restart and repeat on same catalog" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    var tx = try f.catalog.begin(scope);
    defer tx.deinit();
    try db.Orders.grantBatch(&tx, &.{.{ .order_id = "a", .tag = "me" }});
    _ = try tx.commit();
    const filter = bh.Filter{ .endpoint = 80, .tags = &.{"me"} };
    f.service.filters = &.{filter};
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var spill = try db.Budget.Spill.open(t.io, tmp.dir, "orders", 32);
    defer spill.deinit();
    var pool = db.Budget.Pool{ .parent = t.allocator, .limit = 0, .spill = &spill };
    f.service.aggregate_pool = &pool;
    for ([_]u32{ 1, 2 }) |id| {
        f.clients[0] = .{};
        try f.push(80, bh.listVisible(id, 0, 10));
        for (0..100) |_| {
            try f.ticks(1);
            const ring = &f.runtime.bus.submissions;
            if (ring.head == ring.tail) continue;
            const m = ring.messages[ring.head];
            if (m.block_id != 0 and m.target == @as(u16, if (id == 1) 62 else 80)) break;
        } else return error.NoBlockInFlight;
        try f.push(80, bh.message(.cancel, id));
        try f.push(81, bh.message(.drain, id));
        try f.ticks(12);
        try t.expectEqual(bh.Kind.cancelled, f.clients[0].last);
        try t.expectEqual(1, f.clients[0].done);
        try f.clear();
        try t.expectEqual(0, spill.live);
        try t.expectEqual(0, spill.fixed.end_index);
        try t.expect(spill.peak > 0);
        try f.push(81, bh.message(.drain, id));
        try f.ticks(2);
        try t.expectEqual(bh.Kind.drained, f.clients[1].last);
        for (bh.sets) |set| try f.runtime.stop(set);
        for (bh.sets) |set| try f.runtime.start(set);
        try f.ticks(5);
        try t.expect(f.service.ready());
    }
    try checkPage(&f, 3, filter, 0, 10, false);
    try t.expectEqual(1, f.clients[0].total);
}

test "Usage travels to coordinator and returns grouped rows through a borrowed block" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    try f.ticks(5);
    f.service.report_client = 80;
    f.service.report_shards = 2;
    f.service.report_sources = &.{ .{ .name = "links" }, .{ .name = "events" } };
    var tx = try f.catalog.begin(scope);
    defer tx.deinit();
    const layout = db.Table.Layout.column;
    const opts = db.Table.Options{ .partition_width = 2, .shards = 3, .layout = layout };
    var links = try tx.createIndexedTable("links", .{ .table = opts }, &.{
        .{ .id = 1, .name = "solution", .kind = .text }, .{ .id = 2, .name = "func", .kind = .text },
    });
    try links.putBatch(&.{
        .{ .values = &.{ .{ .text = "A" }, .{ .text = "f" } } },
        .{ .values = &.{ .{ .text = "A" }, .{ .text = "g" } } },
        .{ .values = &.{ .{ .text = "B" }, .{ .text = "h" } } },
    });
    var events = try tx.createIndexedTable("events", .{ .table = opts, .indexes = &.{.{ .definition = .{ .name = "func", .columns = &.{.{ .field = 1 }} } }} }, &.{
        .{ .id = 1, .name = "func", .kind = .text }, .{ .id = 2, .name = "user", .kind = .text }, .{ .id = 3, .name = "date", .kind = .int },
    });
    try events.putBatch(&.{
        .{ .values = &.{ .{ .text = "f" }, .{ .text = "u" }, .{ .int = 10 } } },
        .{ .values = &.{ .{ .text = "f" }, .{ .text = "u" }, .{ .int = 11 } } },
        .{ .values = &.{ .{ .text = "g" }, .{ .text = "u" }, .{ .int = 13 } } },
        .{ .values = &.{ .{ .text = "g" }, .{ .text = "v" }, .{ .int = 20 } } },
        .{ .values = &.{ .{ .text = "h" }, .{ .text = "x" }, .{ .int = 21 } } },
    });
    try tx.stageIndexedTable("links", links);
    try tx.stageIndexedTable("events", events);
    _ = try tx.commit();

    const wire = try db.usage.encode(t.allocator);
    defer t.allocator.free(wire);
    var buf: [8192]u8 = undefined;
    @memcpy(buf[0..wire.len], wire);
    const client = rt.Context{ .runtime = &f.runtime, .routine = f.runtime.findRoutine(80).? };
    try client.registerBlock(101, &buf);
    var m = bh.message(.report, 1);
    m.aux = @intCast(wire.len);
    m.block_id = 101;
    m.length = buf.len;
    var pool = db.Budget.Pool{ .parent = t.allocator, .limit = 4096 };
    f.service.report_pool = &pool;
    try client.send(m);
    try f.ticks(3);
    try t.expectEqual(bh.Kind.failed, f.clients[0].last);
    try t.expectEqual(0, pool.live);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var spill = try db.Budget.Spill.open(t.io, tmp.dir, "report", 256);
    defer spill.deinit();
    pool.spill = &spill;
    try client.send(m);
    try f.ticks(3);
    try t.expectEqual(bh.Kind.report_result, f.clients[0].last);
    try t.expect(pool.peak <= pool.limit);
    try t.expect(spill.peak > 0);
    try t.expectEqual(0, spill.live);
    try t.expectEqual(0, pool.live);
    const bytes = client.block(m).?;
    const parsed = try std.json.parseFromSlice(bh.ReportOutput, t.allocator, bytes[0..f.clients[0].total], .{});
    defer parsed.deinit();
    const rows = parsed.value.groups;
    try t.expectEqual(2, rows.len);
    try t.expectEqual(4, rows[0].measures[0].count);
    try t.expectEqual(2, rows[0].measures[1].count);
    try t.expectEqual(20, rows[0].measures[2].value.int);
    try t.expectEqual(0, rows[1].measures[0].count);
    try t.expectEqual(.null_value, rows[1].measures[2]);
    const nodes = db.usage.nodes;
    const combined = db.Report{ .nodes = &.{ nodes[0], nodes[1], nodes[2], nodes[3], .{ .aggregate = .{ .input = 2, .query = .{ .measures = &.{.{ .operation = .count }} } } } } };
    const multi = try combined.encode(t.allocator);
    defer t.allocator.free(multi);
    @memcpy(buf[0..multi.len], multi);
    m.aux = @intCast(multi.len);
    m.kind = @backingInt(bh.Kind.report_all);
    m.request_id += 1;
    try client.send(m);
    try f.ticks(3);
    try t.expectEqual(bh.Kind.report_result, f.clients[0].last);
    const outputs = try std.json.parseFromSlice([]const bh.ReportOutput, t.allocator, client.block(m).?[0..f.clients[0].total], .{});
    defer outputs.deinit();
    try t.expectEqual(2, outputs.value.len);
    try t.expectEqual(4, outputs.value[0].groups[0].measures[0].count);
    try t.expectEqual(5, outputs.value[1].groups[0].measures[0].count);
    try t.expectEqual(0, spill.live);
    f.service.report_sources = &.{
        .{ .name = "links", .where = &.{.{ .field = 1, .op = .eq, .value = .{ .text = "A" } }} },
        .{ .name = "events", .where = &.{.{ .field = 2, .op = .eq, .value = .{ .text = "u" } }} },
    };
    m.kind = @backingInt(bh.Kind.report);
    m.aux = @intCast(wire.len);
    m.request_id += 1;
    @memcpy(buf[0..wire.len], wire);
    try client.send(m);
    try f.ticks(3);
    try t.expectEqual(bh.Kind.report_result, f.clients[0].last);
    const restricted = try std.json.parseFromSlice(bh.ReportOutput, t.allocator, client.block(m).?[0..f.clients[0].total], .{});
    defer restricted.deinit();
    try t.expectEqual(1, restricted.value.groups.len);
    try t.expectEqual(3, restricted.value.groups[0].measures[0].count);
    try t.expectEqual(1, restricted.value.groups[0].measures[1].count);
    try t.expectEqual(13, restricted.value.groups[0].measures[2].value.int);
    f.service.report_sources = f.service.report_sources[0..1];
    @memcpy(buf[0..wire.len], wire);
    try client.send(m);
    try f.ticks(3);
    try t.expectEqual(bh.Kind.failed, f.clients[0].last);
    try t.expectEqual(0, spill.live);
    m.aux = 1;
    try client.send(m);
    try f.ticks(3);
    try t.expectEqual(bh.Kind.failed, f.clients[0].last);
    try client.unregisterBlock(101);
    try f.clear();
}

const Race = struct {
    reply: u32 = 0,
    answers: usize = 0,
    fn receive(ctx: rt.Context, m: rt.Message) rt.Error!void {
        if (m.kind == 0) return error.InvalidConfiguration;
        const self = ctx.data(Race);
        self.reply = m.aux;
        self.answers += 1;
    }
    fn apply(tx: *db.CatalogTransaction, cmd: []const u8) db.Error!u64 {
        const kind = std.mem.readInt(u16, cmd[0..2], .little);
        const key = cmd[2..];
        if (kind == 2) {
            var targets = try tx.indexedTable("targets");
            var hit = (try targets.patchFirst(t.allocator, .{ .where = &.{.{ .field = 1, .op = .eq, .value = .{ .text = "planned" } }}, .order_by = &.{ .{ .field = 2 }, .{ .field = 3 } }, .select = &.{3} }, &.{.{ .field = 1, .value = .{ .text = "claimed" } }})) orelse return 0;
            defer hit.deinit();
            try tx.stageIndexedTable("targets", targets);
            return hit.values[0].uint;
        }
        const name: []const u8 = switch (kind) {
            1 => "days",
            3, 5 => "votes",
            4 => "tokens",
            else => return error.InvalidQuery,
        };
        var kv = try tx.kv(name);
        if (kind == 4 or kind == 5) {
            if (!try kv.delete(key)) return 0;
        } else if (!try kv.compareExchange(key, null, "won")) return 0;
        try tx.stageKV(name, kv);
        if (kind == 1 or kind == 3 or kind == 5) {
            var counts = try tx.kv("counts");
            const counter = if (kind == 1) "credit" else key[0..4];
            const current = try counts.get(t.allocator, counter);
            defer if (current) |v| t.allocator.free(v);
            const n = if (current) |v| v[0] else @as(u8, 0);
            if (kind != 3 and n == 0) return error.Conflict;
            try counts.put(counter, &.{if (kind == 3) n + 1 else n - 1});
            try tx.stageKV("counts", counts);
        }
        return 1;
    }
};
test "two queued clients compete for a day, ordered targets, vote and token, then replay lost replies" {
    var f: Fixture = .{};
    defer f.store.deinit();
    try f.init();
    var setup = try f.catalog.begin(scope);
    defer setup.deinit();
    for ([_][]const u8{ "ops", "days", "votes", "counts" }) |name| _ = try setup.createKV(name, .{});
    var balance = try setup.kv("counts");
    try balance.put("credit", &.{2});
    try setup.stageKV("counts", balance);
    var tokens = try setup.createKV("tokens", .{});
    try tokens.put(&@as([8]u8, @splat(0)), "secret");
    try setup.stageKV("tokens", tokens);
    var targets = try setup.createIndexedTable("targets", .{ .table = .{ .partition_width = 1, .shards = 2 } }, &.{ .{ .id = 1, .name = "state", .kind = .text }, .{ .id = 2, .name = "position", .kind = .uint }, .{ .id = 3, .name = "created", .kind = .uint } });
    for ([_]u64{ 9, 5 }) |id| try targets.putBatch(&.{.{ .values = &.{ .{ .text = "planned" }, .{ .uint = 1 }, .{ .uint = id } } }});
    try setup.stageIndexedTable("targets", targets);
    _ = try setup.commit();
    var writer = bh.Writer{ .catalog = &f.catalog, .scope = scope, .receipts = "ops", .apply = Race.apply };
    var clients: [2]Race = .{ .{}, .{} };
    try f.runtime.install(&.{.{ .id = 91, .autostart = true, .routines = &.{
        .{ .endpoint = 91, .handle = bh.Writer.handle, .user_data = &writer },
        .{ .endpoint = 92, .handle = Race.receive, .user_data = &clients[0] },
        .{ .endpoint = 93, .handle = Race.receive, .user_data = &clients[1] },
    } }});
    for (1..6) |i| {
        const m = rt.Message{ .kind = @intCast(i), .request_id = @intCast(i), .target = 91 };
        for (0..2) |attempt| {
            const before = f.catalog.snapshot;
            try f.push(92, m);
            try f.push(93, m);
            try f.ticks(5);
            try t.expectEqual(if (i == 2) @as(u32, 5) else 1, clients[0].reply);
            try t.expectEqual(if (i == 2) @as(u32, 9) else 0, clients[1].reply);
            if (attempt == 1) try t.expectEqual(before, f.catalog.snapshot);
        }
    }
    for (clients) |client| try t.expectEqual(10, client.answers);
    const view = try f.catalog.view(scope);
    const count = (try (try view.kv("counts")).get(t.allocator, &.{ 0, 0, 0, 0 })).?;
    defer t.allocator.free(count);
    try t.expectEqual(0, count[0]);
    const credit = (try (try view.kv("counts")).get(t.allocator, "credit")).?;
    defer t.allocator.free(credit);
    try t.expectEqual(1, credit[0]);
}
