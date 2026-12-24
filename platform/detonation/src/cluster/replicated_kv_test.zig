const std = @import("std");
const core = @import("vsr-core");
const kv = @import("replicated_kv.zig");
const allocator = std.testing.allocator;
const cluster_id: u128 = 7;
const replicas = 3;
const protocol_size = 2 * 1024 * 1024;
const kv_size = 2 * 1024 * 1024;

const Disk = struct {
    bytes: []u8,

    fn device(self: *Disk) @import("revolution-abi").storage.SectorDevice {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }
    fn coreDevice(self: *Disk) core.Device {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }
    fn read(context: *anyopaque, offset: u64, buffer: []u8) !void {
        const self: *Disk = @ptrCast(@alignCast(context));
        @memcpy(buffer, self.bytes[offset..][0..buffer.len]);
    }
    fn write(context: *anyopaque, offset: u64, buffer: []const u8) !void {
        const self: *Disk = @ptrCast(@alignCast(context));
        @memcpy(self.bytes[offset..][0..buffer.len], buffer);
    }
    fn flush(_: *anyopaque) !void {}
};

const Node = struct {
    owner: *Harness = undefined,
    index: u8 = 0,
    arena: std.heap.ArenaAllocator = undefined,
    disk: Disk = undefined,
    kv_state: kv.State = undefined,
    replica: core.Replica = undefined,
    messaging: core.Messaging = undefined,
    up: bool = false,

    fn apply(context: *anyopaque, operation: u64, payload: []const u8) bool {
        const self: *Node = @ptrCast(@alignCast(context));
        const application = self.kv_state.application();
        return application.apply.?(application.context, operation, payload);
    }
    fn restore(context: *anyopaque, operation: u64) void {
        const self: *Node = @ptrCast(@alignCast(context));
        const application = self.kv_state.application();
        application.restore_through.?(application.recovery_context, operation);
    }
    fn send(context: *anyopaque, peer: u8, bytes: []const u8) void {
        const self: *Node = @ptrCast(@alignCast(context));
        const copy = allocator.dupe(u8, bytes) catch @panic("packet allocation failed");
        self.owner.packets.append(allocator, .{ .from = self.index, .to = peer, .bytes = copy }) catch @panic("packet queue allocation failed");
    }
};

const Harness = struct {
    const Packet = struct { from: u8, to: u8, bytes: []u8 };
    nodes: [replicas]Node = @splat(.{}),
    packets: std.ArrayList(Packet) = .empty,
    trust: ?@import("rutineset").security.Principal = null,
    next_request_id: u128 = 1,

    fn start(self: *Harness, index: usize, format: bool) !void {
        const node = &self.nodes[index];
        node.owner = self;
        node.index = @intCast(index);
        node.arena = .init(allocator);
        errdefer node.arena.deinit();
        const heap = node.arena.allocator();
        try node.kv_state.openPinned(.{
            .device = node.disk.device(),
            .base = protocol_size,
            .size = kv_size,
            .allocator = heap,
        }, self.trust, false);
        try node.replica.open(heap, .{
            .cluster = cluster_id,
            .format = format,
            .membership = try core.Membership.init(replicas, @intCast(index)),
            .device = node.disk.coreDevice(),
            .size = protocol_size,
            .application = .{ .context = node, .apply = Node.apply, .restore_through = Node.restore },
            .transport = .{ .context = node, .send = Node.send },
            .applied = node.kv_state.operation(),
            .election_timeout = @intCast(5 + index * 3),
        });
        node.messaging = .init(&node.replica, .{ .context = node, .send = Node.send });
        node.up = true;
    }

    fn stop(self: *Harness, index: usize) void {
        const node = &self.nodes[index];
        if (!node.up) return;
        node.up = false;
        node.replica.deinit();
        // Simulate losing all volatile state while keeping the disk device.
        node.arena.deinit();
    }

    fn tick(self: *Harness) !void {
        for (&self.nodes) |*node| {
            if (node.up) {
                try node.replica.tick();
                try node.messaging.tick();
            }
        }
        var delivered = self.packets;
        self.packets = .empty;
        var done: usize = 0;
        defer {
            for (delivered.items[done..]) |packet| allocator.free(packet.bytes);
            delivered.deinit(allocator);
        }
        for (delivered.items, 0..) |packet, idx| {
            done = idx + 1;
            defer allocator.free(packet.bytes);
            if (!self.nodes[packet.from].up or !self.nodes[packet.to].up) continue;
            if (core.Messaging.isFrame(packet.bytes)) {
                try self.nodes[packet.to].messaging.receive(packet.from, packet.bytes);
            } else {
                try self.nodes[packet.to].replica.receive(packet.from, packet.bytes);
            }
        }
    }

    fn leader(self: *Harness) usize {
        var best: ?usize = null;
        for (&self.nodes, 0..) |*node, i| {
            if (node.up and node.replica.node.role == .leader) {
                if (best == null or self.nodes[best.?].replica.node.term < node.replica.node.term) best = i;
            }
        }
        return best.?;
    }

    fn put(self: *Harness, value: u8) !u64 {
        return self.request(&.{ @backingInt(kv.Command.put), 1, 0, 'k', value });
    }

    fn request(self: *Harness, payload: []const u8) !u64 {
        const origin = for (&self.nodes, 0..) |*node, i| {
            if (node.up) break i;
        } else return error.NoReplica;
        const id = self.next_request_id;
        self.next_request_id += 1;
        try self.nodes[origin].messaging.submit(id, payload);
        for (0..5000) |_| {
            try self.tick();
            if (self.nodes[origin].messaging.take()) |reply| {
                return if (reply.accepted) reply.operation else 0;
            }
        }
        return error.CommitTimeout;
    }

    fn waitApplied(self: *Harness, op: u64) !void {
        for (0..5000) |_| {
            try self.tick();
            var ready = true;
            for (&self.nodes) |*node| {
                if (node.up and node.kv_state.operation() < op) ready = false;
            }
            if (ready) return;
        }
        return error.ApplyTimeout;
    }

    fn deinit(self: *Harness) void {
        for (self.packets.items) |packet| allocator.free(packet.bytes);
        self.packets.deinit(allocator);
    }
};

test "VSR commits Behemoth KV with a quorum and a restarted primary recovers" {
    const harness = try allocator.create(Harness);
    defer allocator.destroy(harness);
    const sec = @import("rutineset").security;
    const signer = sec.PrivateKey.generate(std.testing.io);
    const cluster = sec.hash("cluster");
    harness.* = .{ .trust = .{ .id = cluster, .key = signer.public_key.toBytes() } };
    defer harness.deinit();

    var disks: usize = 0;
    defer for (harness.nodes[0..disks], 0..) |*node, i| {
        harness.stop(i);
        allocator.free(node.disk.bytes);
    };
    for (0..replicas) |i| {
        harness.nodes[i].disk.bytes = try allocator.alloc(u8, protocol_size + kv_size);
        disks += 1;
        @memset(harness.nodes[i].disk.bytes, 0);
        try harness.start(i, true);
    }

    for (0..100) |_| try harness.tick();
    try std.testing.expectEqual(.leader, harness.nodes[harness.leader()].replica.node.role);
    const subject = sec.hash("node");
    const device_key = sec.PrivateKey.generate(std.testing.io);
    const rotated = sec.PrivateKey.generate(std.testing.io);
    var grant = sec.Access{ .issuer = cluster, .subject = subject, .resource = sec.Rpc.resource("config", "get"), .operation = 1, .expires = 100 };
    try grant.sign(signer);
    const access = grant.id();
    const challenge = sec.hash("challenge");
    const proof = try sec.Rpc.prove(device_key, challenge, grant, "1", "body");
    var distributor = kv.security.Distributor{};
    defer distributor.clear();
    for ([_]kv.security.Action{ .join, .grant, .revoke, .grant, .update_key, .rotate_key, .leave, .join }, 1..) |action, seq| {
        const change = kv.security.Change{ .action = action, .sequence = seq, .subject = subject, .value = if (action == .join) device_key.public_key.toBytes() else if (action == .update_key) rotated.public_key.toBytes() else access, .membership = sec.hash("member") };
        var packet = try change.packet(cluster, signer);
        if (seq == 1) {
            packet[160] ^= 1;
            try harness.waitApplied(try harness.request(&packet));
            try std.testing.expectEqual(0, (try kv.security.version(&harness.nodes[0].kv_state)).sequence);
            packet[160] ^= 1;
        }
        try harness.waitApplied(try harness.request(&packet));
        const state = &harness.nodes[0].kv_state;
        try std.testing.expectEqual(seq == 2 or seq == 4, try kv.security.authorizeRpc(state, challenge, "config", "get", "1", "body", &proof, 99));
        if (seq == 2) {
            try std.testing.expect(!try kv.security.authorizeRpc(state, challenge, "config", "get", "1", "forged", &proof, 99));
            try std.testing.expect(!try kv.security.authorizeRpc(state, sec.hash("next"), "config", "get", "1", "body", &proof, 99));
            const node = (try kv.security.member(state, subject)).?;
            const pin = harness.trust.?;
            var local = sec.Handshake.init(.source, node, @splat(1));
            var remote = sec.Handshake.init(.target, pin, @splat(2));
            const a = try local.identify(remote.local, 1, device_key);
            const b = try remote.identify(local.local, 1, signer);
            var client = try local.finish(remote.local, pin, 1, b);
            defer client.close();
            var server = try remote.finish(local.local, node, 1, a);
            defer server.close();
            var m = sec.Membership{ .node = node, .cluster = pin };
            const frame = try distributor.deliver(std.testing.io, state, &server);
            try m.install(&client, node, 1, &frame);
            try std.testing.expectEqual(distributor.key, (try m.protection(node, 1, access)).key);
            try std.testing.expectError(error.Revoked, m.protection(null, 2, access));
        }
        for (&harness.nodes) |*n| {
            const v = try kv.security.version(&n.kv_state);
            try std.testing.expectEqual(seq, v.sequence);
            try std.testing.expectEqual(seq >= 2 and seq <= 6 and seq != 3, (try kv.security.active(&n.kv_state, subject, access)) != null);
        }
    }
    const first = try harness.put('a');
    try harness.waitApplied(first);
    const docs = @import("services/service_data.zig");
    var buf: [4096]u8 = undefined;
    const query = docs.Query{ .op = .insert, .key = "a", .operationId = "1", .entity = "events", .value = .{ .object = .{} } };
    const root = docs.prefix ++ "test/events";
    const create = try docs.packet(&buf, root, query);
    const original_op = try harness.request(create);
    try harness.waitApplied(original_op);
    const rows_root = docs.prefix ++ "test/columns";
    var rows_buf: [2048]u8 = undefined;
    var row_arena = std.heap.ArenaAllocator.init(allocator);
    defer row_arena.deinit();
    const temp = row_arena.allocator();
    var update = docs.Query{ .op = .commitRows, .entity = "columns", .key = "0", .schemas = try std.json.parseFromSliceLeaky(std.json.Value, temp, "{\"items\":{\"score\":\"int\"}}", .{}), .value = try std.json.parseFromSliceLeaky(std.json.Value, temp, "{\"r_items_0\":{\"score\":1}}", .{}) };
    const added = try harness.request(try docs.packet(&rows_buf, rows_root, update));
    try harness.waitApplied(added);
    const primary = harness.leader();
    harness.stop(primary);
    const second = try harness.put('b');
    try std.testing.expect(second > first);
    try harness.waitApplied(second);
    // Retry after losing the original reply and electing another leader.
    const replay = try harness.request(create);
    try harness.waitApplied(replay);
    update.key = try std.fmt.allocPrint(temp, "{d}", .{added});
    update.value = try std.json.parseFromSliceLeaky(std.json.Value, temp, "{\"r_items_1\":{\"score\":2}}", .{});
    const changed = try harness.request(try docs.packet(&rows_buf, rows_root, update));
    try harness.waitApplied(changed);
    const read = try harness.request(&.{ @backingInt(kv.Command.get), 1, 0, 'k' });
    try std.testing.expect(read > second);
    try harness.waitApplied(read);
    try harness.start(primary, false);
    try harness.waitApplied(read);
    for (&harness.nodes) |*node| {
        try std.testing.expectEqual(kv.security.Version{ .sequence = 8, .epoch = 4 }, try kv.security.version(&node.kv_state));
        try std.testing.expect((try kv.security.member(&node.kv_state, subject)) != null);
        const value = (try node.kv_state.get(allocator, "k")) orelse return error.MissingValue;
        defer allocator.free(value);
        try std.testing.expectEqualStrings("b", value);
    }
    const expected = (try harness.nodes[0].kv_state.get(temp, rows_root)).?;
    for (&harness.nodes) |*node| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        var output = std.Io.Writer.fixed(&buf);
        try docs.result(&node.kv_state, root, query, arena.allocator(), &output);
        try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena.allocator(), "{{\"key\":\"a\",\"revision\":\"{d}\",\"value\":{{}}}}", .{original_op}), output.buffered());
        var conflict = query;
        conflict.key = "z";
        try std.testing.expectError(error.Conflict, docs.result(&node.kv_state, root, conflict, arena.allocator(), &output));
        try std.testing.expectEqualSlices(u8, expected, (try node.kv_state.get(temp, rows_root)).?);
        try docs.verifyCommit(&node.kv_state, rows_root, changed, temp);
        output = std.Io.Writer.fixed(&buf);
        try docs.result(&node.kv_state, rows_root, .{ .op = .readRows, .entity = "columns" }, temp, &output);
        const records = (try std.json.parseFromSliceLeaky(std.json.Value, temp, output.buffered(), .{})).object.get("records").?.object;
        try std.testing.expectEqual(1, records.get("r_items_0").?.object.get("score").?.integer);
        try std.testing.expectEqual(2, records.get("r_items_1").?.object.get("score").?.integer);
    }
    // Open the application from persisted blocks and its published head, with no replica context.
    harness.stop(primary);
    try harness.start(primary, false);
    try std.testing.expectEqualSlices(u8, expected, (try harness.nodes[primary].kv_state.get(temp, rows_root)).?);
    const recovered = (try harness.nodes[primary].kv_state.get(allocator, "k")) orelse return error.MissingValue;
    defer allocator.free(recovered);
    try std.testing.expectEqualStrings("b", recovered);
    try std.testing.expectEqual(read, harness.nodes[primary].kv_state.operation());

    const key = kv.config.root_prefix ++ "test";
    const header = .{ @backingInt(kv.Command.config_publish), key.len, 0 } ++ key.*;
    const config_op = try harness.request(&(header ++ "{\"nested\":{\"enabled\":true},\"values\":[true,false]}".*));
    try harness.waitApplied(config_op);
    const original = (try harness.nodes[primary].kv_state.configuration(key)).?;
    const child = (try kv.config.field(original.kv, allocator, original.hash, "nested")).?;
    const array = (try kv.config.field(original.kv, allocator, original.hash, "values")).?;
    const enabled = (try kv.config.field(original.kv, allocator, child, "enabled")).?;
    // Two parents reference the same immutable KV node without duplicating it.
    try std.testing.expectEqual(enabled, (try kv.config.element(original.kv, allocator, array, 0)).?);
    try std.testing.expect(try kv.config.readBool(original.kv, allocator, enabled));

    const reordered = try harness.request(&(header ++ "{\"values\":[true,false],\"nested\":{\"enabled\":true}}".*));
    try harness.waitApplied(reordered);
    for (&harness.nodes) |*node|
        try std.testing.expectEqual(original.hash, (try node.kv_state.configuration(key)).?.hash);
    harness.stop(primary);
    try harness.start(primary, false);
    const disk_config = (try harness.nodes[primary].kv_state.configuration(key)).?;
    try std.testing.expectEqual(original.hash, disk_config.hash);
    try std.testing.expect(try kv.config.readBool(disk_config.kv, allocator, enabled));
}

test {
    _ = @import("services/script_service.zig");
    _ = @import("services/service_vm.zig");
}

test "Buddy preserves opaque blocks byte for byte without crypto metadata" {
    const sec = @import("rutineset").security;
    const blocks = @import("block-store");
    var bytes: [4608]u8 = @splat(0);
    var disk = Disk{ .bytes = &bytes };
    const store = blocks.Store{ .device = disk.device(), .base = 0, .size = bytes.len };
    const protection = sec.Protection{ .mode = .private, .key = sec.hash("secret"), .epoch = 1, .resource = sec.hash("owner") };
    var block: blocks.Block = @splat(7);
    const auth = try protection.encryptBlock(&block, @splat(1));
    const id = sec.hash(&block);
    try store.put(id, &block);
    try std.testing.expectEqualSlices(u8, &block, bytes[512..]);
    // The existing sector index contains only MOSAIC01 and the address.
    try std.testing.expect(std.mem.allEqual(u8, bytes[40..512], 0));
    var result: blocks.Block = undefined;
    try store.get(id, &result);
    try std.testing.expectEqualSlices(u8, &block, &result);
    try protection.decryptBlock(&result, auth);
    try std.testing.expect(std.mem.allEqual(u8, &result, 7));
    bytes[1024] ^= 1;
    try std.testing.expectError(error.CorruptBlock, store.get(id, &result));
}

test "service schema validation and native column projection survive reopen" {
    const tables = @import("services/service_tables.zig");
    const db = @import("behemoth");
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{
        "[]",
        "{\"a\":{\"x\":\"unknown\"}}",
        "{\"a\":{\"document\":\"int\"}}",
        "{\"a/b\":{}}",
    }) |invalid| {
        try std.testing.expectError(error.Invalid, tables.validate(try std.json.parseFromSliceLeaky(std.json.Value, a, invalid, .{})));
    }
    var store = db.Store.init(a);
    var directory = try db.KV.create(&store, .{});
    const spec = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"items\":{\"x\":\"int\",\"y\":\"text\"}}", .{});
    const rows = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"r_items_0\":{\"x\":1780000000123,\"y\":\"sample\"}}", .{});
    try tables.validate(spec);
    try tables.stage(a, &directory, rows, .column, spec);
    const ref = (try directory.get(a, "\x00titems")).?;
    const table = try db.Table.open(&store, ref[0..32].*);
    const Visitor = struct {
        fn visit(ctx: ?*anyopaque, _: db.Table.Route, _: u64, values: []const db.Value) db.Error!bool {
            const ok: *bool = @ptrCast(@alignCast(ctx.?));
            ok.* = values[0].int == 1780000000123 and std.mem.eql(u8, values[1].text, "sample");
            return true;
        }
    };
    var ok = false;
    _ = try table.scan(.{ .select = &.{ 2, 3 } }, &ok, Visitor.visit);
    try std.testing.expect(ok);
    const changed = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"items\":{\"x\":\"text\",\"y\":\"text\"}}", .{});
    try std.testing.expectError(error.Invalid, tables.stage(a, &directory, rows, .column, changed));
}

test "explicit column creation, atomic append, snapshot reopen and receipt replay" {
    const docs = @import("services/service_data.zig");
    const cols = docs.columns;
    const db = @import("behemoth");
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var store = db.Store.init(allocator);
    defer store.deinit();
    var dir = try db.KV.create(&store, .{});
    const create = docs.Query{ .op = .createColumns, .entity = "series", .key = "1", .schemas = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"series\":{\"n\":\"int\",\"label\":\"text\"}}", .{}) };
    try create.validate();
    var write = docs.Query{ .op = .appendColumns, .entity = "series", .key = "1", .operationId = "batch", .value = try std.json.parseFromSliceLeaky(std.json.Value, a, "[[1,\"a\"],[2,\"b\"],[9,\"c\"]]", .{}) };
    try write.validate();
    try std.testing.expect(!try cols.apply(a, &dir, write, 1));
    try std.testing.expect(try cols.apply(a, &dir, create, 2));
    try std.testing.expect(!try cols.apply(a, &dir, create, 3));
    const initial = dir.snapshot;
    var invalid = write;
    invalid.value = try std.json.parseFromSliceLeaky(std.json.Value, a, "[[1,\"a\"],[2,3]]", .{});
    try std.testing.expectError(error.Invalid, cols.apply(a, &dir, invalid, 4));
    try std.testing.expectEqual(initial, dir.snapshot);
    try std.testing.expect(try cols.apply(a, &dir, write, 5));
    dir = try db.KV.open(&store, dir.snapshot);
    try std.testing.expect(!try cols.apply(a, &dir, write, 6));
    var buf: [1024]u8 = undefined;
    var w = std.Io.Writer.fixed(&buf);
    try cols.result(a, dir, write, 6, &w);
    try std.testing.expectEqualStrings("3", w.buffered());
    try std.testing.expectError(error.Conflict, cols.result(a, dir, invalid, 7, &w));
    var read = docs.Query{ .op = .scanColumns, .entity = "series", .key = "1", .prefix = "active", .offset = 1, .limit = 1, .value = try std.json.parseFromSliceLeaky(std.json.Value, a, "{\"desc\":\"n\",\"rules\":[[\"n\",\"gt\",1]]}", .{}) };
    w = std.Io.Writer.fixed(&buf);
    try cols.result(a, dir, read, null, &w);
    try std.testing.expectEqualStrings("{\"totalCount\":2,\"count\":3,\"sealed\":0,\"groups\":{},\"items\":[{\"n\":2,\"label\":\"b\"}]}", w.buffered());
    const seal = docs.Query{ .op = .sealColumns, .entity = "series", .key = "1" };
    try std.testing.expect(try cols.apply(a, &dir, seal, 8));
    read.prefix = "sealed";
    read.offset = 0;
    w = std.Io.Writer.fixed(&buf);
    try cols.result(a, dir, read, null, &w);
    try std.testing.expectEqualStrings("{\"totalCount\":2,\"count\":3,\"sealed\":3,\"groups\":{},\"items\":[{\"n\":9,\"label\":\"c\"}]}", w.buffered());
}
