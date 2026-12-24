//! Local Detonation node with VSR, Behemoth, Ptah and Mosaic.
const std = @import("std");
const core = @import("vsr-core");
const kv = @import("replicated_kv.zig");
const Configuration = @import("config/config_api.zig").Controller;
const Mosaic = @import("mosaic_controller.zig").Controller;
const hw = @import("artifacts/hw.zig");
const GuestHeap = @import("guest-heap").GuestHeap;
const monitor = @import("control/monitor.zig");
const ptah = @import("control/ptah.zig");
const rt = @import("rutineset");
const storage = @import("revolution-abi").storage;
const SectorDevice = storage.SectorDevice;

pub const enabled = true;
pub const max_replicas = 3;
pub const managed_set = ptah.set_id;
pub const wire_limit = core.wire.frame_size_max;
pub const WireSend = *const fn (index: u8, channel: u2, bytes: []const u8) void;

const cluster_id: u128 = 0x4445544f4e4154494f4e;
const control = 0;
const header_size = storage.min_block_size;
const protocol_size = 64 * storage.max_block_size;
const kv_mib = @import("volumes").kv_mib;
const kv_size = kv_mib * storage.max_block_size;
const mosaic_base = header_size + protocol_size + kv_size;
const legacy_reserve = 16 * storage.max_block_size;
const data_size = protocol_size + kv_size + legacy_reserve;
pub const block_layout: storage.BlockLayout = .{
    .buddy_offset = data_size,
    .legacy_base = mosaic_base,
    .legacy_size = data_size - mosaic_base,
};
const disk_magic = "DTCORE01";
const tick_ns = 10 * std.time.ns_per_ms;

var mosaic: Mosaic = undefined;
var configuration: Configuration = undefined;
const MemoryCache = @import("behemoth").MemoryCache;
var cache: MemoryCache = undefined;
var volume: Region = undefined;
var state: kv.State = undefined;
var allocator: std.mem.Allocator = undefined;
var heap: GuestHeap = undefined;
var node: core.Replica = undefined;
var client: core.Messaging = undefined;
const ReplyCallback = *const fn (u128, u64) void;
var pending_callback: ?ReplyCallback = null;
var pending_token: u128 = 0;
var request_nonce: u128 = 0;
var request_sequence: u32 = 0;
var index: u8 = undefined;
var replica_count: u8 = undefined;
var wire_send: WireSend = undefined;
var clock_ns: u64 = 0;
var wall_ns: u64 = 0;
var next_tick: u64 = 0;
var registered = false;
var step: enum { register_pending, registering, first, wait_view, second, reading, done } = .register_pending;
var client_commit: u64 = 0;
var first_view: ?u64 = null;
var logged_term: u64 = std.math.maxInt(u64);
var logged_leader: ?u8 = null;
var network_ready = false;
var logged_sends: u8 = 0;
var logged_receives: u8 = 0;
var seen: u64 = 0;
const Packet = struct { bytes: []u8 };
const PacketQueue = struct {
    items: [32]Packet = undefined,
    head: usize = 0,
    count: usize = 0,
    fn full(self: *const PacketQueue) bool {
        return self.count == self.items.len;
    }
    fn push_assume_capacity(self: *PacketQueue, packet: Packet) void {
        std.debug.assert(!self.full());
        self.items[(self.head + self.count) % self.items.len] = packet;
        self.count += 1;
    }
    fn pop(self: *PacketQueue) ?Packet {
        if (self.count == 0) return null;
        const packet = self.items[self.head];
        self.head = (self.head + 1) % self.items.len;
        self.count -= 1;
        return packet;
    }
};
var loopback: PacketQueue = .{};
const Region = struct {
    device: SectorDevice,
    base: u64,
    fn interface(self: *Region) core.Device {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }
    fn read(context: *anyopaque, offset: u64, bytes: []u8) !void {
        const self: *Region = @ptrCast(@alignCast(context));
        try self.device.read(self.device.context, self.base + offset, bytes);
    }
    fn write(context: *anyopaque, offset: u64, bytes: []const u8) !void {
        const self: *Region = @ptrCast(@alignCast(context));
        try self.device.write(self.device.context, self.base + offset, bytes);
    }
    fn flush(context: *anyopaque) !void {
        const self: *Region = @ptrCast(@alignCast(context));
        try self.device.flush(self.device.context);
    }
};

pub fn init(options: struct {
    index: u8,
    count: u8,
    nonce: u128,
    epoch: u64,
    now: u64,
    device: SectorDevice,
    blocks: storage.BlockStore,
    memory: []u8,
    send: WireSend,
    api_test: bool,
    kv_test: bool,
}) !void {
    if ((options.count != 1 and options.count != max_replicas) or options.index >= options.count)
        return error.InvalidClusterMembership;
    index = options.index;
    replica_count = options.count;
    const identity = if (replica_count == 1) cluster_id ^ 1 else cluster_id;
    wire_send = options.send;
    testing_ptah = options.api_test;
    testing_kv = options.kv_test;
    heap = .init(options.memory);
    allocator = heap.allocator();
    const device = options.device;
    var header: [header_size]u8 = undefined;
    try device.read(device.context, 0, &header);
    const fresh = for (header) |byte| {
        if (byte != 0) break false;
    } else true;
    reopened = !fresh;
    const recorded_size = std.mem.readInt(u32, header[12..16], .little);
    if (!fresh) {
        std.log.warn("replica header magic_ok={} index={d} count={d} kv_mib={d} expected={d}/{d}/{d}", .{
            std.mem.eql(u8, header[0..8], disk_magic), header[8], header[9], recorded_size, index, replica_count, kv_mib,
        });
    }
    if (!fresh and kv_mib != (if (recorded_size == 0) @as(u32, 128) else recorded_size)) return error.UnexpectedReplicaDisk;
    const recorded_count = if (header[9] == 0) max_replicas else header[9];
    if (!fresh and (!std.mem.eql(u8, header[0..8], disk_magic) or
        header[8] != index or recorded_count != replica_count))
        return error.UnexpectedReplicaDisk;

    wall_ns = options.epoch;
    clock_ns = options.now;
    volume = .{ .device = device, .base = header_size };
    // One bounded Buddy pool per node. Disk remains authoritative on allocation failure.
    const cache_budget = @min(8 * storage.mib, options.memory.len / 8);
    const shared: ?*MemoryCache = if (MemoryCache.init(allocator, cache_budget)) |instance| blk: {
        cache = instance;
        break :blk &cache;
    } else |_| null;
    try state.openPinned(.{
        .cache = shared,
        .device = device,
        .base = header_size + protocol_size,
        .size = kv_size,
        .allocator = allocator,
    }, if (pinned) .{ .id = trust.bytes[0..32].*, .key = trust.bytes[32..].* } else null, fresh);
    state.service_blocks = options.blocks;
    configuration = .{ .state = &state, .allocator = allocator, .submit = submitConfig };
    mosaic = .{
        .index = index,
        .count = replica_count,
        .store = options.blocks,
        .metadata = &state,
        .allocator = allocator,
        .send = wire_send,
        .submit = submitMosaic,
    };
    request_nonce = options.nonce;
    request_sequence = 0;
    pending_callback = null;
    try node.open(allocator, .{
        .cluster = identity,
        .membership = try core.Membership.init(replica_count, index),
        .format = fresh,
        .device = volume.interface(),
        .size = protocol_size,
        .application = .{ .context = &state, .apply = applyCommand, .restore_through = restoreCommands },
        .transport = .{ .context = @constCast(&{}), .send = onSend },
        .applied = state.operation(),
        .election_timeout = 30 + @as(u32, (index + 2) % max_replicas) * 13,
    });
    client = .init(&node, .{ .context = @constCast(&{}), .send = onSend });
    if (fresh) {
        // Mark the fresh Buddy extent before committing the disk header.
        // An unwritten EBS extent may not read as a zero-filled Buddy root.
        const empty_buddy_root: [storage.min_block_size]u8 = @splat(0);
        try device.write(device.context, block_layout.buddy_offset, &empty_buddy_root);
        try device.flush(device.context);
        @memcpy(header[0..8], disk_magic);
        header[8] = index;
        header[9] = replica_count;
        std.mem.writeInt(u32, header[12..16], kv_mib, .little);
        try device.write(device.context, 0, &header);
        try device.flush(device.context);
    }
    try hw.install(mosaic.store);

    std.log.warn("KV REPLICA READY index={} reopened={} op={}", .{ index, !fresh, state.operation() });
}

fn applyCommand(context: *anyopaque, operation: u64, payload: []const u8) bool {
    const application = state.application();
    return application.apply.?(context, operation, payload);
}
fn restoreCommands(context: *anyopaque, operation: u64) void {
    const application = state.application();
    application.restore_through.?(context, operation);
}
fn onSend(_: *anyopaque, remote: u8, bytes: []const u8) void {
    if (testing_kv and logged_sends < 6) {
        logged_sends += 1;
        std.log.warn("VSR SEND node={} peer={} length={}", .{ index, remote, bytes.len });
    }
    if (remote != index) {
        wire_send(remote, 0, bytes);
        return;
    }
    if (loopback.full()) return;
    const copy = allocator.dupe(u8, bytes) catch return;
    loopback.push_assume_capacity(.{ .bytes = copy });
}

pub fn receive(peer: u8, _: bool, bytes: []const u8) void {
    if (testing_kv and logged_receives < 6) {
        logged_receives += 1;
        std.log.warn("VSR RECEIVE node={} peer={} length={}", .{ index, peer, bytes.len });
    }
    if (core.Messaging.isFrame(bytes)) {
        client.receive(peer, bytes) catch |err| std.log.err("VSR request: {s}", .{@errorName(err)});
    } else {
        node.receive(peer, bytes) catch |err| std.log.err("VSR receive: {s}", .{@errorName(err)});
    }
}

pub fn setNetworkReady(ready: bool) void {
    network_ready = ready;
}

fn submitCommand(callback: ReplyCallback, token: u128, payload: []const u8) !void {
    if (pending_callback != null or request_sequence == std.math.maxInt(u32)) return error.ClientBusy;
    request_sequence += 1;
    const id = (request_nonce & (~@as(u128, std.math.maxInt(u32)))) | request_sequence;
    if (id == 0) return error.InvalidRequestId;
    try client.submit(id, payload);
    pending_callback = callback;
    pending_token = token;
}

fn pumpClient() !void {
    try client.tick();
    if (client.take()) |reply| {
        const callback = pending_callback orelse return error.UnexpectedReply;
        const token = pending_token;
        pending_callback = null;
        callback(token, if (reply.accepted) reply.operation else 0);
    }
}

pub fn tick(now: u64) !void {
    clock_ns = now;
    mosaic.pumpFetch(now);
    if (replica_count > 1 and !network_ready) return;
    // Drain local VSR loopback packets immediately (request -> prepare -> commit -> reply)
    // without stalling on the 10 ms periodic heartbeat timer.
    for (0..4) |_| {
        if (loopback.count == 0) break;
        while (loopback.count > 0) {
            const packet = loopback.pop().?;
            receive(index, false, packet.bytes);
            allocator.free(packet.bytes);
        }
        try node.tick();
        try pumpClient();
    }
    // I/O completions may enqueue further WAL operations without loopback traffic.
    if (now < next_tick) return;
    next_tick = now + tick_ns;
    try node.tick();

    try pumpClient();
    if (testing_kv and (logged_term != node.node.term or logged_leader != node.node.leader)) {
        logged_term = node.node.term;
        logged_leader = node.node.leader;
        std.log.warn("VSR NODE index={} term={} role={s} leader={any}", .{ index, node.node.term, @tagName(node.node.role), node.node.leader });
    }
    if (step == .register_pending and node.node.leader != null) {
        registered = true;
        step = .registering;
    }
    if (index == control and testing_kv and pending_api == null and pending_callback == null) {
        switch (step) {
            .register_pending => {},
            .registering => if (registered) {
                try submitCommand(onReply, 0, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'a' });
                step = .first;
            },
            .first => if (client_commit != 0) {
                first_view = node.node.term;
                std.log.warn("KV CLIENT COMMIT value=a op={} primary={}", .{
                    client_commit, node.node.leader orelse index,
                });
                client_commit = 0;
                step = .wait_view;
            },
            .wait_view => if (node.node.leader != null and node.node.term > first_view.?) {
                try submitCommand(onReply, 0, &.{ @backingInt(kv.Command.put), 1, 0, 'k', 'b' });
                step = .second;
            },
            .second => if (client_commit != 0) {
                std.log.warn("KV CLIENT COMMIT value=b op={} primary={}", .{
                    client_commit, node.node.leader orelse index,
                });
                client_commit = 0;
                try submitCommand(onReply, 0, &.{ @backingInt(kv.Command.get), 1, 0, 'k' });
                step = .reading;
            },
            .reading => if (client_commit != 0 and state.operation() >= client_commit) {
                const value = (try state.get(allocator, "k")) orelse return error.MissingValue;
                defer allocator.free(value);
                if (!std.mem.eql(u8, value, "b")) return error.UnexpectedValue;
                std.log.warn("KV CLIENT GET value=b op={}", .{client_commit});
                step = .done;
            },
            .done => {},
        }
    }

    const pending = loopback.count;
    for (0..pending) |_| {
        const packet = loopback.pop().?;
        receive(index, false, packet.bytes);
        allocator.free(packet.bytes);
    }
    if (testing_kv and state.operation() > seen) {
        if (state.get(allocator, "k") catch null) |value| {
            defer allocator.free(value);
            if (value.len == 1) {
                std.log.warn("KV APPLIED index={} value={c} op={}", .{ index, value[0], state.operation() });
                seen = state.operation();
            }
        }
    }
}

fn onReply(token: u128, op: u64) void {
    if (token == recovery_token) {
        recovery_op = op;
        recovery_requested = false;
        return;
    }
    if (pending_api) |*pending| {
        pending.commit = op;
    } else {
        client_commit = op;
    }
}

const ApiRequest = struct { peer: u8, request: ptah.Request, commit: ?u64 = null };
var queued_api: ?ApiRequest = null;
var pending_api: ?ApiRequest = null;
var seen_assignment: ?u64 = null;
var testing_ptah = false;
var testing_kv = false;
var desired_assignment: ?bool = null;
var api_phase: u8 = 0;
var api_retry_at: u64 = 0;
var ptah_agent: ptah.Agent = .{};
var reopened = false;
var recovery_requested = false;
var recovery_op: u64 = 0;
const recovery_token = 1;
const assignment_prefix = kv.config.root_prefix ++ "ptah/";
const AssignmentKey = [assignment_prefix.len + 1]u8;

fn assignmentKey(node_index: u8) AssignmentKey {
    return assignment_prefix.* ++ .{node_index};
}

fn readAssignment(key: AssignmentKey) !bool {
    if (try state.configuration(&key)) |assignment| {
        if (try assignment.unsigned("node") != index or try assignment.unsigned("rutineSet") != managed_set)
            return error.InvalidAssignment;
        return assignment.boolean("running");
    }
    const value = (try state.get(allocator, &ptah.legacyAssignmentKey(index))) orelse return false;
    defer allocator.free(value);
    return std.mem.eql(u8, value, &.{1});
}

pub fn receiveApi(peer: u8, bytes: []const u8) void {
    if (std.mem.startsWith(u8, bytes, "JOB1")) return receiveJob(peer, bytes);
    const decoded = ptah.decode(bytes) catch return;
    if (decoded.kind == .request) {
        if (queued_api == null and pending_api == null)
            queued_api = .{ .peer = peer, .request = decoded.request };
    } else if (testing_ptah) {
        testResponse(peer, decoded.request, decoded.value);
    }
}

fn sendApi(peer: u8, kind: @import("quic-codec").envelope.Kind, request: ptah.Request, value: u8) void {
    var buffer: [536]u8 = undefined;
    const bytes = ptah.encode(&buffer, kind, request.method, &request.id, value) catch unreachable;
    wire_send(peer, 2, bytes);
}

pub fn handlePtah(context: rt.Context, message: rt.Message) rt.Error!void {
    if (incoming_job) |j| {
        if (mosaic.pending_page == null or clock_ns >= j.retry) {
            incoming_job = null;
            mosaic.pending_page = null;
            returnJob(j);
        }
    }
    if (ptah_agent.observe(message)) return;
    if (seen_assignment != state.operation()) {
        const key = assignmentKey(index);
        const desired = readAssignment(key) catch return;
        if (desired and reopened and (recovery_op == 0 or state.operation() < recovery_op)) {
            if (recovery_op == 0 and !recovery_requested and registered and pending_callback == null) {
                submitCommand(onReply, recovery_token, &(.{ @backingInt(kv.Command.get), key.len, 0 } ++ key)) catch return;
                recovery_requested = true;
            }
            return;
        }
        desired_assignment = desired;
        const changed = ptah_agent.reconcile(context, desired) catch |err| switch (err) {
            error.Busy => return,
            else => return err,
        };
        if (changed) std.log.warn("PTAH node={} set={} running={}", .{ index, managed_set, desired });
        seen_assignment = state.operation();
    }

    if (pending_api) |pending| {
        if (pending.commit) |op| {
            if (op == 0 or (state.operation() >= op and (pending.request.method != .deploy or ptah_agent.ready))) {
                const desired = pending.request.method == .deploy;
                const running = context.isRunning(managed_set);
                const code: ptah.Response = if (op == 0 or desired != running) .unavailable else if (running) .running else .stopped;
                sendApi(pending.peer, .response, pending.request, @backingInt(code));
                pending_api = null;
            }
        }
    }
    if (queued_api) |request| {
        if (request.request.method == .status) {
            const result: ptah.Response = if (context.isRunning(managed_set)) .running else .stopped;
            const flags: u8 = if (reopened) ptah.reopened_flag else 0;
            sendApi(request.peer, .response, request.request, @backingInt(result) | flags);
            queued_api = null;
        } else if (registered and pending_callback == null and pending_api == null) {
            const key = assignmentKey(index);
            var buffer: [96]u8 = undefined;
            const json = std.fmt.bufPrint(&buffer, "{{\"node\":{d},\"rutineSet\":{d},\"running\":{s}}}", .{
                index, managed_set, if (request.request.method == .deploy) "true" else "false",
            }) catch unreachable;
            var command: [3 + key.len + buffer.len]u8 = undefined;
            command[0 .. 3 + key.len].* = .{ @backingInt(kv.Command.config_publish), key.len, 0 } ++ key;
            @memcpy(command[3 + key.len ..][0..json.len], json);
            submitCommand(onReply, 0, command[0 .. 3 + key.len + json.len]) catch return;
            if (testing_ptah) std.log.warn("PTAH {s} queued node={}", .{ @tagName(request.request.method), index });
            pending_api = request;
            queued_api = null;
        }
    }
    if (testing_ptah) testTick();
}

fn testRequest() ?struct { destination: u8, method: ptah.Method, expected: ptah.Response } {
    return switch (index) {
        0 => switch (api_phase) {
            0 => .{ .destination = 1, .method = .status, .expected = .stopped },
            1 => .{ .destination = 2, .method = .deploy, .expected = .running },
            2 => .{ .destination = 2, .method = .status, .expected = .running },
            3 => .{ .destination = 2, .method = .stop, .expected = .stopped },
            4 => .{ .destination = 2, .method = .status, .expected = .stopped },
            else => null,
        },
        1 => if (api_phase == 0) .{ .destination = 0, .method = .status, .expected = .stopped } else null,
        else => null,
    };
}

fn testTick() void {
    const request = testRequest() orelse return;
    if (clock_ns < api_retry_at) return;
    api_retry_at = clock_ns + std.time.ns_per_s;
    const id: [8]u8 = .{ index, api_phase, 0, 0, 0, 0, 0, 0 };
    sendApi(request.destination, .request, .{ .method = request.method, .id = id }, 0);
}

fn testResponse(peer: u8, request: ptah.Request, value: u8) void {
    const expected = testRequest() orelse return;
    if (peer != expected.destination or request.method != expected.method or request.id[0] != index or
        request.id[1] != api_phase or value & ~ptah.reopened_flag != @backingInt(expected.expected)) return;
    if (index == 0 and api_phase == 1) std.log.warn("PTAH DEPLOY COMMITTED node=2", .{});
    if (index == 0 and api_phase == 2) {
        if (value & ptah.reopened_flag == 0) return;
        std.log.warn("PTAH RECOVERY OBSERVED node={}", .{peer});
    }
    api_phase += 1;
    api_retry_at = 0;
    if (testRequest() == null) std.log.warn("PTAH API PASS node={}", .{index});
}

var monitor_samples: monitor.Table(max_replicas) = .{};
var monitor_sampler: monitor.Sampler = .{};

pub fn reportNode(runtime: *const rt.Runtime, now: u64, frequency: u64, vcpus: u8) void {
    var sample = monitor_sampler.sample(runtime, now, frequency, .{
        .vcpus = vcpus,
        .kv_heap_bytes = heap.capacity,
        .kv_heap_used_bytes = heap.used_bytes,
        .state_volume_bytes = protocol_size + kv_size,
        .applied_operation = state.operation(),
    }) orelse return;
    sample.setDesired(managed_set, desired_assignment);
    monitor_samples.record(index, sample, now);
    // Bootstrap advertises only members of this provisioned VSR group.
    // Peer identity comes from the mesh, never from the reported node alone.
    const packet = .{ @as(u8, 0), @as(u8, 1), index, replica_count } ++ std.mem.toBytes(cluster_id) ++ std.mem.asBytes(&sample).*;
    for (0..replica_count) |peer| {
        if (peer != index) wire_send(@intCast(peer), 3, &packet);
    }
}

pub fn receiveControl(peer: u8, bytes: []const u8, now: u64) void {
    if (peer >= replica_count or peer == index or bytes.len < 20 or bytes[0] != 0 or bytes[1] != 1 or
        bytes[2] != peer or bytes[3] != replica_count or std.mem.readInt(u128, bytes[4..20], .little) != cluster_id) return;
    const sample = monitor.Report.decode(bytes[20..]) orelse return;
    monitor_samples.record(peer, sample, now);
}

pub fn writeSnapshot(now: u64, writer: *std.Io.Writer) !void {
    try monitor_samples.writeJson(now, replica_count, writer);
}

pub fn nodeNumber() u8 {
    return index + 1;
}

pub fn freshNodes(now: u64) u8 {
    var count: u8 = 0;
    for (monitor_samples.entries[0..replica_count]) |entry| {
        if (entry) |sample| {
            if (now -| sample.received_ns < monitor.stale_ns) count += 1;
        }
    }
    return @max(1, count);
}

pub fn readSetting(pointer: []const u8, writer: *std.Io.Writer) !bool {
    const path = try kv.config.Path.parse(pointer);
    return state.writeSettings(&path, writer);
}

fn submitMosaic(id: u64, command: []const u8) bool {
    if (!registered or pending_callback != null) return false;
    submitCommand(onMosaicReply, id, command) catch return false;
    return true;
}

fn onMosaicReply(token: u128, op: u64) void {
    mosaic.committed(@intCast(token), op);
}

pub fn mosaicRequest(id: u64, method: []const u8, body: []const u8, now: u64, writer: *std.Io.Writer) !?[]const u8 {
    var reachable: u8 = @as(u8, 1) << @as(u3, @intCast(index));
    for (monitor_samples.entries, 0..) |entry, peer| {
        if (entry) |sample| {
            if (now -| sample.received_ns < monitor.stale_ns)
                reachable |= @as(u8, 1) << @as(u3, @intCast(peer));
        }
    }
    return mosaic.request(id, method, body, now, reachable, writer);
}

pub fn receiveMosaic(peer: u8, bytes: []const u8) void {
    mosaic.receive(peer, bytes);
}

fn submitConfig(id: u64, command: []const u8) bool {
    if (!registered or pending_callback != null) return false;
    submitCommand(onConfigReply, id, command) catch return false;
    return true;
}

fn onConfigReply(token: u128, op: u64) void {
    configuration.committed(@intCast(token), op);
}

pub fn configRequest(id: u64, method: []const u8, body: []const u8, now: u64, writer: *std.Io.Writer) !?[]const u8 {
    return configuration.request(id, method, body, now, writer);
}

pub fn writeHw(writer: *std.Io.Writer) !void {
    try hw.write(mosaic.store, writer);
}

pub fn readHw(bytes: *@import("block-store").Block) !usize {
    return hw.read(mosaic.store, bytes);
}

const jobs = @import("control/jobs.zig");
const hs = rt.hash_set;
var worker: jobs.Worker = .{};
const Assignment = struct { peer: u8, id: u64, task: jobs.Task, retry: u64 = 0, remaining: u8 = 64 };
const JobStore = struct {
    missing: ?hs.Hash = null,
    fn get(ctx: *anyopaque, hash: hs.Hash, out: *hs.Page) !void {
        const self: *JobStore = @ptrCast(@alignCast(ctx));
        mosaic.store.get(mosaic.store.context, hash, out) catch |err| {
            if (err == error.NotFound) self.missing = hash;
            return err;
        };
    }
    fn put(_: *anyopaque, hash: hs.Hash, data: *const hs.Page) !void {
        return mosaic.store.put(mosaic.store.context, hash, data);
    }
};
var incoming_job: ?Assignment = null;
const Job = struct {
    id: u64,
    task: jobs.Task,
    candidates: u8,
    locations: u8,
    peer: ?u8 = null,
    sent: u64 = 0,
    result: ?hs.Hash = null,
    page: hs.Page = undefined,
};
var active_job: ?Job = null;
fn receiveJob(peer: u8, packet: []const u8) void {
    if (peer >= replica_count or peer == index or packet.len < 13) return;
    const id = std.mem.readInt(u64, packet[5..13], .little);
    if (packet[4] == 1) {
        if (packet.len != 77 or incoming_job != null) return;
        incoming_job = .{ .id = id, .peer = peer, .task = .{ .program = packet[13..45].*, .input = packet[45..77].* } };
        return;
    }
    const j = if (active_job) |*v| v else return;
    if (j.id != id or j.peer != peer or j.result != null) return;
    if (packet[4] == 3 and packet.len == 13) {
        j.peer = null;
        return;
    }
    if (packet[4] != 2 or packet.len != 45 + 4096) return;
    const h = hs.digest(packet[45..][0..4096]);
    if (!std.mem.eql(u8, &h, packet[13..45])) return;
    j.page = packet[45..][0..4096].*;
    j.result = h;
}
fn returnJob(j: Assignment) void {
    var packet: [45 + 4096]u8 = undefined;
    packet[0..4].* = "JOB1".*;
    std.mem.writeInt(u64, packet[5..13], j.id, .little);
    var store: JobStore = .{};
    const h = worker.run(.{ .context = &store, .get = JobStore.get, .put = JobStore.put }, j.task) catch {
        if (store.missing) |missing| {
            if (j.remaining > 0) {
                if (mosaic.fetchDependency(j.id, missing)) |_| {
                    var queued = j;
                    queued.remaining -= 1;
                    queued.retry = clock_ns + 300 * std.time.ns_per_ms;
                    incoming_job = queued;
                    return;
                } else |_| {}
            }
        }
        if (j.peer == index) {
            if (active_job) |*job| if (job.id == j.id) {
                job.peer = null;
            };
            return;
        }
        packet[4] = 3;
        wire_send(j.peer, 2, packet[0..13]);
        return;
    };
    if (j.peer == index) {
        if (active_job) |*job| if (job.id == j.id and job.peer == index) {
            job.result = h;
            job.page = worker.executor.data;
        };
        return;
    }
    packet[4] = 2;
    packet[13..45].* = h;
    packet[45..].* = worker.executor.data;
    wire_send(j.peer, 2, &packet);
}
pub fn jobRequest(id: u64, method: []const u8, body: []const u8, now: u64, writer: *std.Io.Writer) !?[]const u8 {
    if (!std.mem.eql(u8, method, "run")) return "unknown_method";
    if (active_job == null or active_job.?.id != id) {
        const args = std.json.parseFromSlice([2][]const u8, allocator, body, .{}) catch return "invalid_arguments";
        defer args.deinit();
        var task: jobs.Task = undefined;
        for (args.value, [_]*hs.Hash{ &task.program, &task.input }) |s, h| {
            if (s.len != 64) return "invalid_arguments";
            _ = std.fmt.hexToBytes(h, s) catch return "invalid_arguments";
        }
        const locations = try mosaic.locations(task.input);
        if (locations == 0) return "not_found";
        const programs = try mosaic.locations(task.program);
        if (programs == 0) return "not_found";
        active_job = .{ .id = id, .task = task, .candidates = locations | programs, .locations = locations };
    }
    const j = &active_job.?;
    if (j.result == null and j.peer != null and now -| j.sent >= 2 * std.time.ns_per_s) j.peer = null;
    if (j.peer == null) {
        const selected = jobs.choose(&monitor_samples, now, j.candidates, j.locations) orelse return "unavailable";
        j.peer = selected;
        j.candidates &= ~(@as(u8, 1) << @intCast(selected));
        j.sent = now;
        if (selected == index) {
            if (incoming_job != null) {
                j.peer = null;
                return null;
            }
            incoming_job = .{ .id = id, .peer = index, .task = j.task };
        } else {
            var packet: [77]u8 = undefined;
            packet[0..5].* = "JOB1\x01".*;
            std.mem.writeInt(u64, packet[5..13], id, .little);
            packet[13..45].* = j.task.program;
            packet[45..77].* = j.task.input;
            wire_send(selected, 2, &packet);
        }
    }
    const hash = j.result orelse return null;
    var sink: [512]u8 = undefined;
    var out = std.Io.Writer.fixed(&sink);
    var reachable: u8 = 0;
    for (monitor_samples.entries, 0..) |entry, i| if (entry) |sample| {
        if (now -| sample.received_ns < monitor.stale_ns) reachable |= @as(u8, 1) << @intCast(i);
    };
    const code = try mosaic.publishPage(id, &j.page, now, reachable, &out) orelse return null;
    if (code.len != 0) return code;
    const hex = std.fmt.bytesToHex(hash, .lower);
    try std.json.Stringify.value(.{ .hash = hex[0..], .node = j.peer.? }, .{}, writer);
    return "";
}

pub const script_service = @import("services/script_service.zig");
pub var script: script_service.Service = .{ .state = &state, .submit = submitScript, .clock = &clock_ns, .epoch = &wall_ns };

pub fn installScripts(ctx: rt.Context) !void {
    script.store = mosaic.store;
    try script.register(ctx);
}

fn submitScript(id: u32, command: []const u8) bool {
    if (!registered or pending_callback != null) return false;
    submitCommand(onScriptReply, id, command) catch return false;
    return true;
}
fn onScriptReply(token: u128, op: u64) void {
    script.committed(@intCast(token), op);
}

const trust = @import("trust");
pub const pinned = trust.enabled;

pub fn authorize(challenge: rt.security.Key, service: []const u8, method: []const u8, request_id: []const u8, payload: []const u8, auth: []const u8) bool {
    return kv.security.authorizeRpc(&state, challenge, service, method, request_id, payload, auth, (wall_ns + clock_ns) / std.time.ns_per_s) catch false;
}

pub fn submitSecurity(payload: []const u8) bool {
    if (!registered or pending_callback != null or payload.len != @sizeOf(kv.security.Change.Packet) or payload[0] != @backingInt(kv.Command.security)) return false;
    const pin = state.trust orelse return false;
    if (!std.mem.eql(u8, payload[11..43], &pin.id) or !rt.security.verify(pin.key, payload[3..148], payload[148..][0..64].*)) return false;
    submitCommand(securityReply, 0, payload) catch return false;
    return true;
}
fn securityReply(_: u128, _: u64) void {}
