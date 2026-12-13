//! Coordinates Mosaic over the native WT mesh and the VSR-backed Behemoth KV.
const std = @import("std");
const block_store = @import("block-store");
const kv = @import("replicated_kv.zig");

const Hash = block_store.Hash;
const Block = block_store.Block;
const Encoder = std.base64.standard.Encoder;
const Decoder = std.base64.standard.Decoder;
const Key = [kv.mosaic_key_prefix.len + @sizeOf(Hash)]u8;
const Method = enum { put, get, stat, repair };
const Stage = enum { lookup, fetch, store, publish };
const Kind = enum(u8) { store = 1, ack, fetch, data, fetch_dependency, dependency };
const retry_ns = 300 * std.time.ns_per_ms;
const timeout_ns = 8 * std.time.ns_per_s;

const Operation = struct {
    id: u64,
    method: Method,
    hash: Hash,
    deadline: u64,
    desired: u8 = 0,
    nodes: u8 = 0,
    acked: u8 = 0,
    previous_nodes: u8 = 0,
    bytes: Block = undefined,
    have_bytes: bool = false,
    stage: Stage = .lookup,
    commit: ?u64 = null,
    submitted: bool = false,
    retry_at: u64 = 0,

    fn advance(self: *Operation, stage: Stage) void {
        self.stage = stage;
        self.submitted = false;
        self.commit = null;
        self.retry_at = 0;
    }
};

pub const Controller = struct {
    index: u8,
    count: u8,
    store: @import("revolution-abi").storage.BlockStore,
    metadata: *kv.State,
    allocator: std.mem.Allocator,
    send: *const fn (u8, u2, []const u8) void,
    submit: *const fn (u64, []const u8) bool,
    active: ?Operation = null,

    // Independent of the gateway request: a worker may need a code/config
    // page while the gateway is publishing or fetching a different block.
    pending_page: ?struct { id: u64, hash: Hash, nodes: u8 } = null,
    pub fn fetchDependency(self: *Controller, id: u64, hash: Hash) !void {
        const nodes = try self.locations(hash) & ~bit(self.index);
        if (nodes == 0) return error.NotFound;
        self.pending_page = .{ .id = id, .hash = hash, .nodes = nodes };
        for (0..self.count) |i| if (nodes & bit(@intCast(i)) != 0) {
            self.sendPacket(@intCast(i), .fetch_dependency, id, hash, null);
        };
    }

    pub fn committed(self: *Controller, id: u64, operation: u64) void {
        if (self.active) |*active| {
            if (active.id == id and active.submitted) active.commit = operation;
        }
    }

    pub fn request(self: *Controller, id: u64, method_name: []const u8, body: []const u8, now: u64, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        const method = std.meta.stringToEnum(Method, method_name) orelse return "unknown_method";
        if (self.active == null or self.active.?.id != id) {
            // The gateway only exposes one active stream and retires the old connection.
            self.active = null;
            self.active = self.parse(id, method, body, now) catch return "invalid_arguments";
        }
        const result = try self.progress(&self.active.?, now, reachable, writer);
        if (result != null) self.active = null;
        return result;
    }

    /// Publish a local result using the same replica acknowledgements and
    /// VSR commit as a client put, without a JSON/base64 round trip.
    pub fn publishPage(self: *Controller, id: u64, page: *const Block, now: u64, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        if (self.active == null or self.active.?.id != id) {
            const hash = block_store.digest(page);
            const copies = @popCount(try self.locations(hash));
            self.active = .{ .method = .put, .id = id, .hash = hash, .bytes = page.*, .have_bytes = true, .desired = if (copies == 0) @min(self.count, 2) else copies, .deadline = now + timeout_ns };
        }
        const result = try self.progress(&self.active.?, now, reachable, writer);
        if (result != null) self.active = null;
        return result;
    }

    pub fn locations(self: *Controller, hash: Hash) !u8 {
        const key = kv.mosaic_key_prefix.* ++ hash;
        const value = (try self.metadata.get(self.allocator, &key)) orelse return 0;
        defer self.allocator.free(value);
        if (value.len != 2) return error.InvalidMetadata;
        return value[1];
    }

    fn parse(self: *Controller, id: u64, method: Method, body: []const u8, now: u64) !Operation {
        var active: Operation = .{ .id = id, .method = method, .hash = undefined, .deadline = now + timeout_ns };
        // Organic's generic NRPC command sends a JSON array of strings.
        const parsed = try std.json.parseFromSlice([]const []const u8, self.allocator, body, .{});
        defer parsed.deinit();
        const args = parsed.value;
        if (method == .put) {
            if (args.len != 2 or try Decoder.calcSizeForSlice(args[0]) != block_store.block_size)
                return error.InvalidArguments;
            try Decoder.decode(&active.bytes, args[0]);
            active.desired = try std.fmt.parseInt(u8, args[1], 10);
            if (active.desired == 0 or active.desired > self.count) return error.InvalidArguments;
            active.hash = block_store.digest(&active.bytes);
            active.have_bytes = true;
        } else {
            if (args.len != 1 or args[0].len != 64) return error.InvalidArguments;
            _ = try std.fmt.hexToBytes(&active.hash, args[0]);
        }
        return active;
    }

    fn progress(self: *Controller, active: *Operation, now: u64, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        if (now >= active.deadline) return "unavailable";
        const key: Key = kv.mosaic_key_prefix.* ++ active.hash;
        switch (active.stage) {
            .lookup, .publish => {
                if (!active.submitted) {
                    const read = .{ @backingInt(kv.Command.get), key.len, 0 } ++ key;
                    const publish = .{ @backingInt(kv.Command.mosaic_publish), key.len, 0 } ++ key ++ .{ active.desired, active.acked, active.previous_nodes };
                    active.submitted = self.submit(active.id, if (active.stage == .lookup) &read else &publish);
                    return null;
                }
                const op = active.commit orelse return null;
                if (op == 0) return "unavailable";
                if (self.metadata.operation() < op) return null;
                const value = self.metadata.get(self.allocator, &key) catch return "unavailable";
                defer if (value) |bytes| self.allocator.free(bytes);
                if (value) |bytes| {
                    if (bytes.len != 2 or bytes[0] == 0 or @popCount(bytes[1]) != bytes[0] or
                        bytes[1] >> @as(u3, @intCast(self.count)) != 0) return "invalid_metadata";
                    if (active.method == .put and active.desired != bytes[0]) return "replica_conflict";
                    active.desired = bytes[0];
                    if (active.stage == .publish) {
                        if (active.method == .repair and active.nodes != bytes[1]) return "replica_conflict";
                        return writeResult(active, reachable, writer);
                    }
                    active.nodes = bytes[1];
                    switch (active.method) {
                        .stat, .put => return writeResult(active, reachable, writer),
                        .get, .repair => active.advance(.fetch),
                    }
                } else {
                    if (active.method != .put) return "not_found";
                    if (active.stage == .publish) return "unavailable";
                    const candidates = if (@popCount(reachable) >= active.desired)
                        reachable
                    else
                        (@as(u8, 1) << @as(u3, @intCast(self.count))) - 1;
                    for (0..self.count) |offset| {
                        const peer: u8 = @intCast((@as(usize, active.hash[0]) + offset) % self.count);
                        active.nodes |= candidates & bit(peer);
                        if (@popCount(active.nodes) == active.desired) break;
                    }
                    active.advance(.store);
                }
            },
            .fetch => {
                if (!active.have_bytes and now >= active.retry_at) {
                    active.retry_at = now + retry_ns;
                    if (active.nodes & bit(self.index) != 0) {
                        if (self.store.get(self.store.context, active.hash, &active.bytes)) |_| {
                            active.have_bytes = true;
                        } else |_| {}
                    }
                    if (!active.have_bytes) self.sendTo(active.nodes & ~bit(self.index), .fetch, active, null);
                }
                if (active.have_bytes) {
                    if (active.method == .get) return writeResult(active, reachable, writer);
                    active.previous_nodes = active.nodes;
                    if (@popCount(reachable) >= active.desired) {
                        active.nodes &= reachable;
                        for (0..self.count) |peer| {
                            if (@popCount(active.nodes) == active.desired) break;
                            active.nodes |= reachable & bit(@intCast(peer));
                        }
                    }
                    active.advance(.store);
                }
            },
            .store => {
                if (now >= active.retry_at and active.acked != active.nodes) {
                    active.retry_at = now + retry_ns;
                    const missing = active.nodes & ~active.acked;
                    if (missing & bit(self.index) != 0) {
                        if (self.store.put(self.store.context, active.hash, &active.bytes)) |_| {
                            active.acked |= bit(self.index);
                        } else |_| {}
                    }
                    self.sendTo(missing & ~bit(self.index), .store, active, &active.bytes);
                }
                if (active.acked == active.nodes) {
                    if (active.method == .repair and active.nodes == active.previous_nodes)
                        return writeResult(active, reachable, writer);
                    active.advance(.publish);
                }
            },
        }
        return null;
    }

    fn bit(peer: u8) u8 {
        return @as(u8, 1) << @as(u3, @intCast(peer));
    }

    fn writeResult(active: *const Operation, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        var nodes: [8]u16 = undefined;
        var len: usize = 0;
        for (0..nodes.len) |peer| {
            if (active.nodes & bit(@intCast(peer)) == 0) continue;
            nodes[len] = @intCast(peer);
            len += 1;
        }
        const hash = std.fmt.bytesToHex(active.hash, .lower);
        const available = @popCount(active.nodes & reachable);
        if (active.method == .get) {
            var encoded: [Encoder.calcSize(block_store.block_size)]u8 = undefined;
            try std.json.Stringify.value(.{
                .hash = hash[0..],
                .data = Encoder.encode(&encoded, &active.bytes),
            }, .{}, writer);
        } else {
            try std.json.Stringify.value(.{
                .hash = hash[0..],
                .replicas = active.desired,
                .nodes = nodes[0..len],
                .reachable_replicas = available,
                .degraded = available < active.desired,
            }, .{}, writer);
        }
        return "";
    }

    const packet_header_size = 1 + @sizeOf(u64) + @sizeOf(Hash);

    fn sendPacket(self: *Controller, peer: u8, kind: Kind, id: u64, hash: Hash, bytes: ?*const Block) void {
        var packet: [packet_header_size + @sizeOf(Block)]u8 = undefined;
        packet[0] = @backingInt(kind);
        std.mem.writeInt(u64, packet[1..9], id, .little);
        packet[9..][0..@sizeOf(Hash)].* = hash;
        const head = packet_header_size;
        if (bytes) |data| @memcpy(packet[head..], data);
        self.send(peer, 3, packet[0..if (bytes == null) head else packet.len]);
    }

    fn sendTo(self: *Controller, mask: u8, kind: Kind, active: *const Operation, bytes: ?*const Block) void {
        for (0..self.count) |peer| {
            if (mask & bit(@intCast(peer)) != 0) self.sendPacket(@intCast(peer), kind, active.id, active.hash, bytes);
        }
    }

    pub fn receive(self: *Controller, peer: u8, packet: []const u8) void {
        const head = packet_header_size;
        if (peer >= self.count or peer == self.index or packet.len < head) return;
        const kind = std.enums.fromInt(Kind, packet[0]) orelse return;
        const id = std.mem.readInt(u64, packet[1..9], .little);
        const hash = packet[9..][0..@sizeOf(Hash)].*;
        if (packet.len != head + if (kind == .store or kind == .data or kind == .dependency) @sizeOf(Block) else @as(usize, 0)) return;
        switch (kind) {
            .store => {
                self.store.put(self.store.context, hash, packet[head..][0..@sizeOf(Block)]) catch return;
                self.sendPacket(peer, .ack, id, hash, null);
            },
            .dependency => {
                const wanted = self.pending_page orelse return;
                if (wanted.id != id or wanted.nodes & bit(peer) == 0 or !std.mem.eql(u8, &hash, &wanted.hash)) return;
                const page = packet[head..][0..@sizeOf(Block)];
                if (!block_store.valid(hash, page)) return;
                self.store.put(self.store.context, hash, page) catch return;
                self.pending_page = null;
            },
            .fetch, .fetch_dependency => {
                var block: Block = undefined;
                self.store.get(self.store.context, hash, &block) catch return;
                self.sendPacket(peer, if (kind == .fetch) .data else .dependency, id, hash, &block);
            },
            .ack, .data => {
                const active = if (self.active) |*operation| operation else return;
                if (active.id != id or !std.mem.eql(u8, &active.hash, &hash) or active.nodes & bit(peer) == 0) return;
                if (kind == .ack and active.stage == .store) active.acked |= bit(peer);
                if (kind == .data and active.stage == .fetch and block_store.valid(hash, packet[head..][0..@sizeOf(Block)])) {
                    active.bytes = packet[head..][0..@sizeOf(Block)].*;
                    active.have_bytes = true;
                }
            },
        }
    }
};
