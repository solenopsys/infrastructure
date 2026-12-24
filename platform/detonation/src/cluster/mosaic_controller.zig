//! Coordinates Mosaic over the native WT mesh and the VSR-backed Behemoth KV.
//! Supports all 9 BuddyBlocks power-of-two size classes (4 KiB .. 1 MiB).
const std = @import("std");
const block_store = @import("block-store");
const storage = @import("revolution-abi").storage;
const kv = @import("replicated_kv.zig");

const Hash = block_store.Hash;
const Block = block_store.Block;
const Encoder = std.base64.standard.Encoder;
const Decoder = std.base64.standard.Decoder;
const Key = [kv.mosaic_key_prefix.len + @sizeOf(Hash)]u8;
const Method = enum { put, get, stat, repair };
const Stage = enum { lookup, fetch, store, publish };
const Kind = enum(u8) { store = 1, ack, fetch, data, fetch_dependency, dependency, credit_ack };
const retry_ns = 3000 * std.time.ns_per_ms;
const timeout_ns = 20 * std.time.ns_per_s;
const credit_window_slots: u32 = 4; // Matches Application.shared_count in quic_mesh.zig

const CreditWindow = struct {
    capacity: u32 = credit_window_slots,
    credits: u32 = credit_window_slots,

    fn reset(self: *CreditWindow) void {
        self.credits = self.capacity;
    }

    fn tryConsume(self: *CreditWindow) bool {
        if (self.credits == 0) return false;
        self.credits -= 1;
        return true;
    }

    fn replenish(self: *CreditWindow) void {
        if (self.credits < self.capacity) self.credits += 1;
    }
};

pub const min_block_size: usize = storage.min_block_size;
pub const max_block_size: usize = storage.max_block_size;
pub const max_size_class: u8 = storage.max_size_class;
const wire_chunk_blocks: usize = 12;
const wire_chunk_size: usize = wire_chunk_blocks * min_block_size;

// Static BSS buffers (keeps 256 KiB boot stack clean for up to 1 MiB BuddyBlocks).
var active_block_buf: [max_block_size]u8 = undefined;
var peer_scratch_buf: [max_block_size]u8 = undefined;
var b64_scratch: [Encoder.calcSize(max_block_size)]u8 = undefined;

const RxAssembly = struct {
    id: u64 = 0,
    hash: Hash = @splat(0),
    total_len: usize = 0,
    received: usize = 0,
    kind: Kind = .store,
};

const TxFetch = struct {
    peer: u8,
    kind: Kind,
    id: u64,
    hash: Hash,
    total_len: usize,
    offset: usize = 0,
    window: CreditWindow = .{},
};

fn sizeClassFor(len: usize) ?u8 {
    if (len < min_block_size or len > max_block_size or !std.math.isPowerOfTwo(len)) return null;
    var c: u8 = 0;
    while ((@as(usize, min_block_size) << @intCast(c)) < len) : (c += 1) {}
    return c;
}

fn lenForClass(size_class: u8) usize {
    return @as(usize, min_block_size) << @intCast(@min(size_class, max_size_class));
}

fn digestSlice(bytes: []const u8) Hash {
    var out: Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &out, .{});
    return out;
}

fn validSlice(hash: Hash, bytes: []const u8) bool {
    const actual = digestSlice(bytes);
    return std.mem.eql(u8, &actual, &hash);
}

const Operation = struct {
    borrowed: ?[]const u8 = null,
    raw_reply: bool = false,
    id: u64,
    method: Method,
    hash: Hash,
    deadline: u64,
    desired: u8 = 0,
    nodes: u8 = 0,
    acked: u8 = 0,
    previous_nodes: u8 = 0,
    size_class: u8 = 0,
    block_len: usize = min_block_size,
    have_bytes: bool = false,
    stage: Stage = .lookup,
    commit: ?u64 = null,
    submitted: bool = false,
    retry_at: u64 = 0,
    window: CreditWindow = .{},
    send_offset: usize = 0,

    fn advance(self: *Operation, stage: Stage) void {
        self.stage = stage;
        self.submitted = false;
        self.commit = null;
        self.retry_at = 0;
        self.window.reset();
        self.send_offset = 0;
    }

    fn slice(self: *const Operation) []u8 {
        return active_block_buf[0..self.block_len];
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
    group: storage.VerifiedGroup = .{},
    active: ?Operation = null,
    rx_assembly: RxAssembly = .{},
    tx_fetch: ?TxFetch = null,
    prof_count: u64 = 0,
    prof_parse_ns: u64 = 0,
    prof_store_ns: u64 = 0,
    prof_publish_ns: u64 = 0,
    prof_stage_start: u64 = 0,

    // Independent of the gateway request: a worker may need a code/config
    // page while the gateway is publishing or fetching a different block.
    pending_page: ?struct { id: u64, hash: Hash, nodes: u8 } = null,

    fn storePut(self: *Controller, hash: Hash, bytes: []const u8) !void {
        if (self.store.put_verified) |put| {
            var group = storage.VerifiedGroup{ .count = 1 };
            group.classes[0] = sizeClassFor(bytes.len) orelse return error.InvalidBlockSize;
            group.hashes[0] = hash;
            try put(self.store.context, &group, bytes);
        } else if (bytes.len == 4096) {
            try self.store.put(self.store.context, hash, bytes[0..4096]);
        } else if (self.store.put_var) |f| {
            try f(self.store.context, hash, bytes);
        } else return error.InvalidBlockSize;
        if (self.metadata.volume.cache) |cache| cache.putIn(.mosaic, hash, bytes, 0, 0) catch {};
    }

    fn storeGet(self: *Controller, hash: Hash, bytes: []u8) !void {
        if (self.metadata.volume.cache) |cache| {
            if (cache.getIn(.mosaic, hash, 0)) |hit| {
                if (hit.len != bytes.len) return error.InvalidBlockSize;
                @memcpy(bytes, hit);
                return;
            }
        }
        if (bytes.len == 4096) {
            try self.store.get(self.store.context, hash, bytes[0..4096]);
        } else if (self.store.get_var) |f| {
            try f(self.store.context, hash, bytes);
        } else return error.InvalidBlockSize;
        if (self.metadata.volume.cache) |cache| cache.putIn(.mosaic, hash, bytes, 0, 0) catch {};
    }

    pub fn fetchDependency(self: *Controller, id: u64, hash: Hash) !void {
        const nodes = try self.locations(hash) & ~bit(self.index);
        if (nodes == 0) return error.NotFound;
        self.pending_page = .{ .id = id, .hash = hash, .nodes = nodes };
        for (0..self.count) |i| if (nodes & bit(@intCast(i)) != 0) {
            self.sendControl(@intCast(i), .fetch_dependency, id, hash, 0);
        };
    }

    pub fn committed(self: *Controller, id: u64, operation: u64) void {
        if (self.active) |*active| {
            if (active.id == id and active.submitted) active.commit = operation;
        }
    }

    // Binary layout: count:u8, count size classes, concatenated payloads.
    // Distributed placement still requires the per-block acknowledgement path.
    fn putBatch(self: *Controller, id: u64, body: []const u8, now: u64, writer: *std.Io.Writer) !?[]const u8 {
        if (self.count != 1 or self.index != 0) return "unsupported_placement";
        const put = self.store.put_verified orelse return "unsupported_store";
        if (self.active == null or self.active.?.id != id) {
            if (body.len == 0 or body[0] == 0 or body[0] > storage.group_limit or body.len < 1 + @as(usize, body[0])) return "invalid_arguments";
            var group = storage.VerifiedGroup{ .count = body[0] };
            const data = body[1 + group.count ..];
            var rest = data;
            var blocks: [storage.group_limit][]const u8 = undefined;
            var all_present = true;
            for (body[1 .. 1 + group.count], 0..) |class, i| {
                if (class > max_size_class) return "invalid_arguments";
                const len = lenForClass(class);
                if (len > rest.len) return "invalid_arguments";
                blocks[i] = rest[0..len];
                rest = rest[len..];
                group.classes[i] = class;
                const hash = digestSlice(blocks[i]);
                for (group.hashes[0..i]) |*prior| if (std.mem.eql(u8, prior, &hash)) return "duplicate_hash";
                group.hashes[i] = hash;
                const nodes = self.locations(hash) catch return "unavailable";
                if (nodes != 0 and nodes != 1) return "replica_conflict";
                if (nodes == 0) all_present = false;
            }
            if (rest.len != 0) return "invalid_arguments";
            if (!all_present) {
                put(self.store.context, &group, data) catch return "unavailable";
                if (self.metadata.volume.cache) |cache| {
                    for (blocks[0..group.count], 0..) |block, i| cache.putIn(.mosaic, group.hashes[i], block, 0, 0) catch {};
                }
            }
            self.group = group;
            self.active = .{
                .id = id,
                .method = .put,
                .hash = group.hashes[0],
                .deadline = now + timeout_ns,
                .stage = .publish,
                .submitted = all_present,
                .commit = if (all_present) self.metadata.operation() else null,
            };
        }
        const op = &self.active.?;
        if (now >= op.deadline) return "unavailable";
        const group = &self.group;
        if (!op.submitted) {
            var command: [3 + 33 * storage.group_limit]u8 = undefined;
            command[0] = @backingInt(kv.Command.mosaic_group);
            std.mem.writeInt(u16, command[1..3], @intCast(group.count * 33), .little);
            for (0..group.count) |i| {
                const record = command[3 + i * 33 ..][0..33];
                @memcpy(record[0..32], &group.hashes[i]);
                record[32] = group.classes[i];
            }
            op.submitted = self.submit(id, command[0 .. 3 + 33 * group.count]);
            return null;
        }
        const committed_op = op.commit orelse return null;
        if (committed_op == 0) return "unavailable";
        if (self.metadata.operation() < committed_op) return null;
        var hashes: [storage.group_limit][64]u8 = undefined;
        var result: [storage.group_limit][]const u8 = undefined;
        for (0..group.count) |i| {
            if ((self.locations(group.hashes[i]) catch return "unavailable") != 1) return "unavailable";
            hashes[i] = std.fmt.bytesToHex(group.hashes[i], .lower);
            result[i] = &hashes[i];
        }
        try std.json.Stringify.value(.{ .hashes = result[0..group.count] }, .{}, writer);
        return "";
    }

    /// The gateway owns body until this request finishes or is superseded.
    pub fn request(self: *Controller, id: u64, method_name: []const u8, body: []const u8, now: u64, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        if (std.mem.eql(u8, method_name, "put_batch")) {
            const result = try self.putBatch(id, body, now, writer);
            if (result != null) self.active = null;
            return result;
        }
        const is_raw_put = std.mem.eql(u8, method_name, "put_raw");
        const is_raw_get = std.mem.eql(u8, method_name, "get_raw");
        const method: Method = if (is_raw_get) .get else if (is_raw_put) .put else (std.meta.stringToEnum(Method, method_name) orelse return "unknown_method");
        if (self.active == null or self.active.?.id != id) {
            self.active = null;
            self.active = if (is_raw_get) blk: {
                if (body.len != 32) return "invalid_arguments";
                break :blk Operation{ .id = id, .method = .get, .hash = body[0..32].*, .raw_reply = true, .deadline = now + timeout_ns };
            } else if (is_raw_put)
                (self.parseRawPut(id, body, now) catch return "invalid_arguments")
            else
                (self.parse(id, method, body, now) catch return "invalid_arguments");
        }
        const result = try self.progress(&self.active.?, now, reachable, writer);
        if (result != null) self.active = null;
        return result;
    }

    /// Binary zero-Base64/zero-JSON parser for `mosaic.put_raw`: `[replicas: u8] ++ raw_block`.
    fn parseRawPut(self: *Controller, id: u64, body: []const u8, now: u64) !Operation {
        if (body.len < 1 + min_block_size) return error.InvalidArguments;
        const desired = body[0];
        if (desired == 0 or desired > self.count) return error.InvalidArguments;
        const raw = body[1..];
        const sc = sizeClassFor(raw.len) orelse return error.InvalidArguments;
        const hash = digestSlice(raw);
        self.prof_stage_start = now;
        return .{
            .id = id,
            .method = .put,
            .hash = hash,
            .deadline = now + timeout_ns,
            .desired = desired,
            .size_class = sc,
            .block_len = raw.len,
            .borrowed = raw,
            .have_bytes = true,
        };
    }

    /// Publish a local 4 KiB result page using the same replica acknowledgements and VSR commit.
    pub fn publishPage(self: *Controller, id: u64, page: *const Block, now: u64, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        if (self.active == null or self.active.?.id != id) {
            const hash = block_store.digest(page);
            const copies = @popCount(try self.locations(hash));
            @memcpy(active_block_buf[0..4096], page);
            self.active = .{
                .method = .put,
                .id = id,
                .hash = hash,
                .size_class = 0,
                .block_len = 4096,
                .have_bytes = true,
                .desired = if (copies == 0) @min(self.count, 2) else copies,
                .deadline = now + timeout_ns,
            };
        }
        const result = try self.progress(&self.active.?, now, reachable, writer);
        if (result != null) self.active = null;
        return result;
    }

    pub fn locations(self: *Controller, hash: Hash) !u8 {
        const key = kv.mosaic_key_prefix.* ++ hash;
        const value = (try self.metadata.get(self.allocator, &key)) orelse return 0;
        defer self.allocator.free(value);
        if (value.len != 2 and value.len != 3) return error.InvalidMetadata;
        return value[1];
    }

    /// Zero-allocation parser for JSON string arrays `["arg0"]` or `["arg0","arg1"]`.
    /// Avoids copying 1.4 MiB base64 payloads inside the guest heap arena.
    fn extractJsonString(slice: []const u8, pos: *usize) ![]const u8 {
        while (pos.* < slice.len and (slice[pos.*] == ' ' or slice[pos.*] == ',' or slice[pos.*] == '\n' or slice[pos.*] == '\r' or slice[pos.*] == '\t')) : (pos.* += 1) {}
        if (pos.* >= slice.len or slice[pos.*] != '"') return error.InvalidArguments;
        pos.* += 1;
        const start = pos.*;
        while (pos.* < slice.len and slice[pos.*] != '"') : (pos.* += 1) {
            if (slice[pos.*] == '\\') return error.InvalidArguments;
        }
        if (pos.* >= slice.len) return error.InvalidArguments;
        const result = slice[start..pos.*];
        pos.* += 1;
        return result;
    }

    fn parse(self: *Controller, id: u64, method: Method, body: []const u8, now: u64) !Operation {
        var active: Operation = .{ .id = id, .method = method, .hash = undefined, .deadline = now + timeout_ns };
        var pos: usize = 0;
        while (pos < body.len and body[pos] == ' ') : (pos += 1) {}
        if (pos >= body.len or body[pos] != '[') return error.InvalidArguments;
        pos += 1;
        const arg0 = try extractJsonString(body, &pos);
        if (method == .put) {
            const arg1 = try extractJsonString(body, &pos);
            const decoded_len = try Decoder.calcSizeForSlice(arg0);
            const sc = sizeClassFor(decoded_len) orelse return error.InvalidArguments;
            try Decoder.decode(active_block_buf[0..decoded_len], arg0);
            active.desired = try std.fmt.parseInt(u8, arg1, 10);
            if (active.desired == 0 or active.desired > self.count) return error.InvalidArguments;
            active.size_class = sc;
            active.block_len = decoded_len;
            active.hash = digestSlice(active_block_buf[0..decoded_len]);
            active.have_bytes = true;
        } else {
            if (arg0.len != 64) return error.InvalidArguments;
            _ = try std.fmt.hexToBytes(&active.hash, arg0);
        }
        return active;
    }

    fn progress(self: *Controller, active: *Operation, now: u64, reachable: u8, writer: *std.Io.Writer) !?[]const u8 {
        if (now >= active.deadline) return "unavailable";
        const key: Key = kv.mosaic_key_prefix.* ++ active.hash;
        switch (active.stage) {
            .lookup, .publish => {
                // Fast local read for `mosaic.stat`, `mosaic.put`, and immutable `mosaic.get`
                // (avoids a full 3-node VSR round-trip when metadata is already committed locally).
                if (active.stage == .lookup and (active.method == .stat or active.method == .put or active.method == .get)) {
                    const value = self.metadata.get(self.allocator, &key) catch return "unavailable";
                    defer if (value) |bytes| self.allocator.free(bytes);
                    if (value) |bytes| {
                        if ((bytes.len != 2 and bytes.len != 3) or bytes[0] == 0 or @popCount(bytes[1]) != bytes[0] or
                            bytes[1] >> @as(u3, @intCast(self.count)) != 0) return "invalid_metadata";
                        if (active.method == .put and active.desired != bytes[0]) return "replica_conflict";
                        active.desired = bytes[0];
                        active.nodes = bytes[1];
                        active.size_class = if (bytes.len == 3) bytes[2] else 0;
                        active.block_len = lenForClass(active.size_class);
                        if (active.method == .get) {
                            active.advance(.fetch);
                            return null;
                        }
                        return writeResult(active, reachable, writer);
                    }
                    if (active.method == .stat) return "not_found";
                    if (active.method == .put) {
                        self.prof_parse_ns +%= now -| self.prof_stage_start;
                        self.prof_stage_start = now;
                        active.nodes = selectPlacementMask(active.hash, self.count, active.desired, reachable);
                        active.advance(.store);
                        return null;
                    }
                    // For `.get` miss locally, fall through to VSR `.get` in case this replica is lagging.
                }

                if (!active.submitted) {
                    if (active.stage == .lookup) {
                        const read = .{ @backingInt(kv.Command.get), key.len, 0 } ++ key;
                        active.submitted = self.submit(active.id, &read);
                    } else if (active.size_class == 0) {
                        const publish = .{ @backingInt(kv.Command.mosaic_publish), key.len, 0 } ++ key ++ .{ active.desired, active.acked, active.previous_nodes };
                        active.submitted = self.submit(active.id, &publish);
                    } else {
                        const publish = .{ @backingInt(kv.Command.mosaic_publish), key.len, 0 } ++ key ++ .{ active.desired, active.acked, active.previous_nodes, active.size_class };
                        active.submitted = self.submit(active.id, &publish);
                    }
                    return null;
                }
                const op = active.commit orelse return null;
                if (op == 0) return "unavailable";
                if (self.metadata.operation() < op) return null;
                const value = self.metadata.get(self.allocator, &key) catch return "unavailable";
                defer if (value) |bytes| self.allocator.free(bytes);
                if (value) |bytes| {
                    if ((bytes.len != 2 and bytes.len != 3) or bytes[0] == 0 or @popCount(bytes[1]) != bytes[0] or
                        bytes[1] >> @as(u3, @intCast(self.count)) != 0) return "invalid_metadata";
                    if (active.method == .put and active.desired != bytes[0]) return "replica_conflict";
                    active.desired = bytes[0];
                    active.size_class = if (bytes.len == 3) bytes[2] else 0;
                    active.block_len = lenForClass(active.size_class);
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
                    active.nodes = selectPlacementMask(active.hash, self.count, active.desired, reachable);
                    active.advance(.store);
                }
            },
            .fetch => {
                if (!active.have_bytes and now >= active.retry_at) {
                    active.retry_at = now + retry_ns;
                    if (active.nodes & bit(self.index) != 0) {
                        if (self.storeGet(active.hash, active.slice())) |_| {
                            active.have_bytes = true;
                        } else |_| {}
                    }
                    if (!active.have_bytes) {
                        for (0..self.count) |peer| {
                            if ((active.nodes & ~bit(self.index)) & bit(@intCast(peer)) != 0)
                                self.sendControl(@intCast(peer), .fetch, active.id, active.hash, active.size_class);
                        }
                    }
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
                if (active.acked != active.nodes) {
                    const missing = active.nodes & ~active.acked;
                    if (missing & bit(self.index) != 0) {
                        if (self.storePut(active.hash, active.borrowed orelse active.slice())) |_| {
                            active.acked |= bit(self.index);
                        } else |_| {}
                    }
                    const remote_missing = missing & ~bit(self.index);
                    if (remote_missing != 0) {
                        if (active.send_offset < active.block_len) {
                            while (active.send_offset < active.block_len and active.window.tryConsume()) {
                                const chunk = @min(wire_chunk_size, active.block_len - active.send_offset);
                                for (0..self.count) |peer| {
                                    if (remote_missing & bit(@intCast(peer)) != 0)
                                        self.sendOneFragment(@intCast(peer), .store, active.id, active.hash, active.borrowed orelse active.slice(), active.send_offset, chunk);
                                }
                                active.send_offset += chunk;
                            }
                            if (active.send_offset >= active.block_len and active.retry_at == 0)
                                active.retry_at = now + retry_ns;
                        } else if (now >= active.retry_at) {
                            active.send_offset = 0;
                            active.window.reset();
                            active.retry_at = 0;
                        }
                    }
                }
                if (active.acked == active.nodes) {
                    self.prof_store_ns +%= now -| self.prof_stage_start;
                    self.prof_stage_start = now;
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

    /// Deterministically balance BuddyBlocks across all `count` cluster nodes by hash,
    /// independent of which node acts as the ingress controller.
    pub fn selectPlacementMask(hash: Hash, count: u8, desired: u8, reachable: u8) u8 {
        const candidates = if (@popCount(reachable) >= desired)
            reachable
        else
            (@as(u8, 1) << @as(u3, @intCast(count))) - 1;
        var mask: u8 = 0;
        for (0..count) |offset| {
            const peer: u8 = @intCast((@as(usize, hash[0]) + offset) % count);
            mask |= candidates & bit(peer);
            if (@popCount(mask) == desired) break;
        }
        return mask;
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
            if (active.raw_reply) {
                try writer.writeAll(active.slice());
                return "";
            }
            const b64_len = Encoder.calcSize(active.block_len);
            const encoded = Encoder.encode(b64_scratch[0..b64_len], active.slice());
            try std.json.Stringify.value(.{
                .hash = hash[0..],
                .size = active.block_len,
                .data = encoded,
            }, .{}, writer);
        } else {
            try std.json.Stringify.value(.{
                .hash = hash[0..],
                .size = active.block_len,
                .replicas = active.desired,
                .nodes = nodes[0..len],
                .reachable_replicas = available,
                .degraded = available < active.desired,
            }, .{}, writer);
        }
        return "";
    }

    // Wire header: [kind(1), id(8), hash(32), total_len(4), offset(4)] = 49 bytes
    const packet_header_size = 1 + @sizeOf(u64) + @sizeOf(Hash) + 8;

    fn sendControl(self: *Controller, peer: u8, kind: Kind, id: u64, hash: Hash, size_class: u8) void {
        var packet: [packet_header_size]u8 = undefined;
        packet[0] = @backingInt(kind);
        std.mem.writeInt(u64, packet[1..9], id, .little);
        packet[9..][0..@sizeOf(Hash)].* = hash;
        std.mem.writeInt(u32, packet[41..45], @intCast(lenForClass(size_class)), .little);
        std.mem.writeInt(u32, packet[45..49], 0, .little);
        self.send(peer, 3, &packet);
    }

    fn sendOneFragment(self: *Controller, peer: u8, kind: Kind, id: u64, hash: Hash, full: []const u8, off: usize, chunk: usize) void {
        var packet: [packet_header_size + wire_chunk_size]u8 = undefined;
        packet[0] = @backingInt(kind);
        std.mem.writeInt(u64, packet[1..9], id, .little);
        packet[9..][0..@sizeOf(Hash)].* = hash;
        std.mem.writeInt(u32, packet[41..45], @intCast(full.len), .little);
        std.mem.writeInt(u32, packet[45..49], @intCast(off), .little);
        @memcpy(packet[packet_header_size..][0..chunk], full[off..][0..chunk]);
        self.send(peer, 3, packet[0 .. packet_header_size + chunk]);
    }

    fn sendBlockFragments(self: *Controller, peer: u8, kind: Kind, id: u64, hash: Hash, bytes: []const u8) void {
        var off: usize = 0;
        while (off < bytes.len) {
            const chunk = @min(wire_chunk_size, bytes.len - off);
            self.sendOneFragment(peer, kind, id, hash, bytes, off, chunk);
            off += chunk;
        }
    }

    pub fn pumpFetch(self: *Controller, now: u64) void {
        _ = now;
        const tx = if (self.tx_fetch) |*t| t else return;
        while (tx.offset < tx.total_len and tx.window.tryConsume()) {
            const chunk = @min(wire_chunk_size, tx.total_len - tx.offset);
            self.sendOneFragment(tx.peer, tx.kind, tx.id, tx.hash, peer_scratch_buf[0..tx.total_len], tx.offset, chunk);
            tx.offset += chunk;
        }
        if (tx.offset >= tx.total_len) self.tx_fetch = null;
    }

    pub fn receive(self: *Controller, peer: u8, packet: []const u8) void {
        const head = packet_header_size;
        if (peer >= self.count or peer == self.index or packet.len < head) return;
        const kind = std.enums.fromInt(Kind, packet[0]) orelse return;
        const id = std.mem.readInt(u64, packet[1..9], .little);
        const hash = packet[9..][0..@sizeOf(Hash)].*;
        const total_len: usize = std.mem.readInt(u32, packet[41..45], .little);
        const offset: usize = std.mem.readInt(u32, packet[45..49], .little);
        const payload = packet[head..];

        switch (kind) {
            .ack => {
                const active = if (self.active) |*op| op else return;
                if (active.id == id and std.mem.eql(u8, &active.hash, &hash) and active.nodes & bit(peer) != 0 and active.stage == .store)
                    active.acked |= bit(peer);
            },
            .credit_ack => {
                if (self.active) |*op| {
                    if (op.id == id and op.stage == .store) op.window.replenish();
                }
                if (self.tx_fetch) |*tx| {
                    if (tx.id == id and tx.peer == peer) tx.window.replenish();
                }
            },
            .fetch, .fetch_dependency => {
                const len = if (sizeClassFor(total_len) != null) total_len else min_block_size;
                self.storeGet(hash, peer_scratch_buf[0..len]) catch return;
                const reply_kind: Kind = if (kind == .fetch) .data else .dependency;
                if (len <= wire_chunk_size) {
                    self.sendOneFragment(peer, reply_kind, id, hash, peer_scratch_buf[0..len], 0, len);
                } else {
                    self.tx_fetch = .{
                        .peer = peer,
                        .kind = reply_kind,
                        .id = id,
                        .hash = hash,
                        .total_len = len,
                    };
                }
            },
            .store, .data, .dependency => {
                if (sizeClassFor(total_len) == null or offset + payload.len > total_len) return;
                if (self.rx_assembly.id != id or !std.mem.eql(u8, &self.rx_assembly.hash, &hash) or
                    self.rx_assembly.total_len != total_len or self.rx_assembly.kind != kind)
                {
                    self.rx_assembly = .{ .id = id, .hash = hash, .total_len = total_len, .received = 0, .kind = kind };
                }
                @memcpy(peer_scratch_buf[offset..][0..payload.len], payload);
                if (offset == self.rx_assembly.received) {
                    self.rx_assembly.received += payload.len;
                } else if (offset + payload.len > self.rx_assembly.received) {
                    self.rx_assembly.received = offset + payload.len;
                }
                if (self.rx_assembly.received < total_len) {
                    self.sendControl(peer, .credit_ack, id, hash, sizeClassFor(total_len) orelse 0);
                    return;
                }
                const full = peer_scratch_buf[0..total_len];
                if (!validSlice(hash, full)) return;

                switch (kind) {
                    .store => {
                        self.storePut(hash, full) catch return;
                        self.sendControl(peer, .ack, id, hash, sizeClassFor(total_len) orelse 0);
                    },
                    .dependency => {
                        const wanted = self.pending_page orelse return;
                        if (wanted.id != id or wanted.nodes & bit(peer) == 0 or !std.mem.eql(u8, &hash, &wanted.hash)) return;
                        self.storePut(hash, full) catch return;
                        self.pending_page = null;
                    },
                    .data => {
                        const active = if (self.active) |*op| op else return;
                        if (active.id == id and std.mem.eql(u8, &active.hash, &hash) and active.nodes & bit(peer) != 0 and
                            active.stage == .fetch and active.block_len == total_len)
                        {
                            @memcpy(active.slice(), full);
                            active.have_bytes = true;
                        }
                    },
                    else => {},
                }
            },
        }
    }
};
