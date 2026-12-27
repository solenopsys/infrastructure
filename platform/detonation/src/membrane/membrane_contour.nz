//! Three-node WT/QUIC contour protocol connecting:
//!   VM 1: User Node (Detonation + local Mosaic BuddyBlocks + MembraneUplink)
//!   VM 2: Membrane Gate (Detonation + membrane.AdmissionController + behemoth.MemoryCache)
//!   VM 3: Expansion Citadel (Detonation + expansion.Orchestrator + expansion.BlockDirectory)
//!
//! All messages travel over real TLS 1.3 / WT QUIC bidirectional streams using
//! a compact, deterministic binary frame (`MCTR` header + optional BuddyBlocks payload).
const std = @import("std");
const behemoth = @import("behemoth");
const expansion = @import("expansion");
const membrane = @import("membrane");

pub const magic = "MCTR";
pub const header_size: usize = 64;
pub const max_payload_size: usize = 4096;
pub const max_frame_size: usize = header_size + max_payload_size;

pub const valid_auth_tag: u32 = 0x501E_0001;
pub const bad_auth_tag: u32 = 0xBAD0_0000;

pub const Kind = enum(u8) {
    register_cluster = 1,
    announce_block = 2,
    locate_block = 3,
    cache_put = 4,
    fetch_block = 5,
    reply = 6,
    withdraw_block = 7,
    service_call = 8,
};

pub const Status = enum(u8) {
    ok = 0,
    ok_cache_hit = 1,
    ok_citadel_hit = 2,
    not_found = 3,
    denied_auth = 4,
    denied_rate_limit = 5,
    corrupt_block = 6,
    bad_request = 7,
};

pub const Frame = struct {
    kind: Kind = .reply,
    status: Status = .ok,
    region: u16 = 0,
    req_id: u32 = 0,
    auth_tag: u32 = 0,
    cluster_id: u32 = 0,
    ip: [4]u8 = .{ 0, 0, 0, 0 },
    port: u16 = 0,
    payload_len: u32 = 0,
    hash: [32]u8 = @splat(0),
};

pub fn encodeFrame(frame: Frame, payload: []const u8, out: []u8) !usize {
    if (payload.len > max_payload_size or out.len < header_size + payload.len) return error.BufferTooSmall;
    @memset(out[0..header_size], 0);
    @memcpy(out[0..4], magic);
    out[4] = @backingInt(frame.kind);
    out[5] = @backingInt(frame.status);
    std.mem.writeInt(u16, out[6..8], frame.region, .little);
    std.mem.writeInt(u32, out[8..12], frame.req_id, .little);
    std.mem.writeInt(u32, out[12..16], frame.auth_tag, .little);
    std.mem.writeInt(u32, out[16..20], frame.cluster_id, .little);
    @memcpy(out[20..24], &frame.ip);
    std.mem.writeInt(u16, out[24..26], frame.port, .little);
    std.mem.writeInt(u32, out[28..32], @intCast(payload.len), .little);
    @memcpy(out[32..64], &frame.hash);
    if (payload.len != 0) @memcpy(out[header_size..][0..payload.len], payload);
    return header_size + payload.len;
}

pub const DecodedFrame = struct {
    frame: Frame,
    payload: []const u8,
    consumed: usize,
};

/// Try to decode one complete frame from `buf`. Returns `null` if more stream bytes are needed.
pub fn decodeFrame(buf: []const u8) !?DecodedFrame {
    if (buf.len < header_size) return null;
    if (!std.mem.eql(u8, buf[0..4], magic)) return error.BadMagic;
    const payload_len = std.mem.readInt(u32, buf[28..32], .little);
    if (payload_len > max_payload_size) return error.PayloadTooLarge;
    const total = header_size + payload_len;
    if (buf.len < total) return null;

    const kind = std.enums.fromInt(Kind, buf[4]) orelse return error.BadKind;
    const status = std.enums.fromInt(Status, buf[5]) orelse return error.BadStatus;
    return .{
        .frame = .{
            .kind = kind,
            .status = status,
            .region = std.mem.readInt(u16, buf[6..8], .little),
            .req_id = std.mem.readInt(u32, buf[8..12], .little),
            .auth_tag = std.mem.readInt(u32, buf[12..16], .little),
            .cluster_id = std.mem.readInt(u32, buf[16..20], .little),
            .ip = buf[20..24].*,
            .port = std.mem.readInt(u16, buf[24..26], .little),
            .payload_len = payload_len,
            .hash = buf[32..64].*,
        },
        .payload = buf[header_size..total],
        .consumed = total,
    };
}

fn tagToToken(tag: u32) membrane.types.AuthToken {
    var raw: [4]u8 = undefined;
    std.mem.writeInt(u32, &raw, tag, .little);
    return membrane.types.deriveGateId(&raw);
}

/// VM 1 — User Node (Detonation + local Mosaic BuddyBlocks block).
pub const UserNode = struct {
    pub const Stage = enum(u8) {
        send_bad_auth = 0,
        wait_bad_auth,
        send_register_cluster,
        wait_register_cluster,
        send_announce_block,
        wait_announce_block,
        send_locate_cold,
        wait_locate_cold,
        send_cache_put,
        wait_cache_put,
        send_fetch_hot,
        wait_fetch_hot,
        send_inventory,
        wait_inventory,
        done,
    };

    stage: Stage = .send_bad_auth,
    local_block: [max_payload_size]u8 = @splat(0x5A),
    local_hash: [32]u8 = undefined,
    donor_ip: [4]u8 = .{ 0, 0, 0, 0 },
    donor_port: u16 = 0,
    verified_sha256: bool = false,

    pub fn init() UserNode {
        var self = UserNode{};
        self.local_block[0] = 'B';
        self.local_block[1] = 'U';
        self.local_block[2] = 'D';
        self.local_block[3] = 'Y';
        self.local_hash = behemoth.MemoryCache.computeHash(&self.local_block);
        return self;
    }

    /// Produce the next outbound frame for VM 2 (Membrane Gate), if ready to send.
    pub fn nextOutbound(self: *UserNode, out: []u8) !?usize {
        switch (self.stage) {
            .send_bad_auth => {
                self.stage = .wait_bad_auth;
                return try encodeFrame(.{
                    .kind = .locate_block,
                    .req_id = 1,
                    .auth_tag = bad_auth_tag,
                    .region = 1,
                    .hash = self.local_hash,
                }, &.{}, out);
            },
            .send_register_cluster => {
                self.stage = .wait_register_cluster;
                return try encodeFrame(.{
                    .kind = .register_cluster,
                    .req_id = 2,
                    .auth_tag = valid_auth_tag,
                    .cluster_id = 101,
                    .ip = .{ 10, 44, 0, 1 },
                    .port = 4434,
                    .region = 1,
                }, &.{}, out);
            },
            .send_announce_block => {
                self.stage = .wait_announce_block;
                return try encodeFrame(.{
                    .kind = .announce_block,
                    .req_id = 3,
                    .auth_tag = valid_auth_tag,
                    .cluster_id = 101,
                    .region = 1,
                    .hash = self.local_hash,
                }, &.{}, out);
            },
            .send_locate_cold => {
                self.stage = .wait_locate_cold;
                return try encodeFrame(.{
                    .kind = .locate_block,
                    .req_id = 4,
                    .auth_tag = valid_auth_tag,
                    .region = 1,
                    .hash = self.local_hash,
                }, &.{}, out);
            },
            .send_cache_put => {
                self.stage = .wait_cache_put;
                return try encodeFrame(.{
                    .kind = .cache_put,
                    .req_id = 5,
                    .auth_tag = valid_auth_tag,
                    .region = 1,
                    .hash = self.local_hash,
                }, &self.local_block, out);
            },
            .send_fetch_hot => {
                self.stage = .wait_fetch_hot;
                return try encodeFrame(.{
                    .kind = .fetch_block,
                    .req_id = 6,
                    .auth_tag = valid_auth_tag,
                    .region = 1,
                    .hash = self.local_hash,
                }, &.{}, out);
            },
            .send_inventory => {
                self.stage = .wait_inventory;
                return try encodeFrame(.{
                    .kind = .service_call,
                    .req_id = 7,
                    .auth_tag = valid_auth_tag,
                    .hash = self.local_hash,
                }, "inventory.sources", out);
            },
            else => return null,
        }
    }

    /// Process a reply frame from VM 2 (Membrane Gate).
    pub fn onReply(self: *UserNode, decoded: DecodedFrame) !void {
        const f = decoded.frame;
        if (f.kind != .reply) return error.UnexpectedFrame;
        switch (self.stage) {
            .wait_bad_auth => {
                if (f.req_id != 1 or f.status != .denied_auth) return error.ExpectedAuthDenial;
                self.stage = .send_register_cluster;
            },
            .wait_register_cluster => {
                if (f.req_id != 2 or f.status != .ok) return error.RegisterClusterFailed;
                self.stage = .send_announce_block;
            },
            .wait_announce_block => {
                if (f.req_id != 3 or f.status != .ok) return error.AnnounceBlockFailed;
                self.stage = .send_locate_cold;
            },
            .wait_locate_cold => {
                if (f.req_id != 4 or f.status != .ok_citadel_hit) return error.LocateColdFailed;
                if (f.cluster_id != 101 or !std.mem.eql(u8, &f.ip, &.{ 10, 44, 0, 1 }) or f.port != 4434) {
                    return error.WrongDonorEndpoint;
                }
                self.donor_ip = f.ip;
                self.donor_port = f.port;
                self.stage = .send_cache_put;
            },
            .wait_cache_put => {
                if (f.req_id != 5 or f.status != .ok) return error.CachePutFailed;
                self.stage = .send_fetch_hot;
            },
            .wait_fetch_hot => {
                if (f.req_id != 6 or f.status != .ok_cache_hit) return error.ExpectedCacheHit;
                if (decoded.payload.len != max_payload_size) return error.BadBlockLength;
                const actual_hash = behemoth.MemoryCache.computeHash(decoded.payload);
                if (!std.mem.eql(u8, &actual_hash, &self.local_hash)) return error.Sha256Mismatch;
                self.verified_sha256 = true;
                self.stage = .send_inventory;
            },
            .wait_inventory => {
                if (f.req_id != 7 or f.status != .ok or decoded.payload.len != 8 or
                    std.mem.readInt(u64, decoded.payload[0..8], .little) != 101) return error.InvalidInventory;
                self.stage = .done;
            },
            else => return error.UnexpectedReply,
        }
    }

    pub fn isDone(self: *const UserNode) bool {
        return self.stage == .done and self.verified_sha256;
    }
};

pub const GateAction = union(enum) {
    reply_to_user: usize,
    forward_to_expansion: usize,
    none,
};

/// VM 2 — Membrane Gate (Detonation + membrane.AdmissionController + behemoth.MemoryCache).
pub const GateNode = struct {
    admission: membrane.admission.AdmissionController,
    cache: behemoth.MemoryCache,
    pending: ?u32 = null,
    routes: []const []const u8 = &.{ "inventory.sources", "inventory.blocks" },
    cluster_id: u32 = 101,
    denied_auth: u32 = 0,
    cache_hits: u32 = 0,
    citadel_forwards: u32 = 0,

    pub fn init(allocator: std.mem.Allocator) !GateNode {
        var adm = membrane.admission.AdmissionController.init(allocator, .{
            .max_requests_per_window = 32,
            .rate_window_ms = 10_000,
            .require_auth = true,
        });
        errdefer adm.deinit();
        try adm.addToken(tagToToken(valid_auth_tag));

        const cache = try behemoth.MemoryCache.init(allocator, 64 * 1024);
        return .{
            .admission = adm,
            .cache = cache,
        };
    }

    pub fn deinit(self: *GateNode) void {
        self.cache.deinit();
        self.admission.deinit();
    }

    /// Handle an inbound frame from VM 1 (User Node).
    pub fn onUserFrame(self: *GateNode, decoded: DecodedFrame, out: []u8, now_ms: u64) !GateAction {
        const f = decoded.frame;

        // 1. Boundary admission check via membrane.AdmissionController
        const decision = try self.admission.admit(.{
            .client_id = self.cluster_id,
            .token = tagToToken(f.auth_tag),
            .is_public_read = false,
        }, now_ms);
        if (decision != .allow) {
            self.denied_auth += 1;
            const n = try encodeFrame(.{
                .kind = .reply,
                .status = if (decision == .deny_rate_limit) .denied_rate_limit else .denied_auth,
                .req_id = f.req_id,
            }, &.{}, out);
            return .{ .reply_to_user = n };
        }

        // 2. Local Behemoth MemoryCache operations (0 Citadel calls!)
        switch (f.kind) {
            .cache_put => {
                self.cache.putVerified(f.hash, decoded.payload, 30_000, now_ms) catch {
                    const n = try encodeFrame(.{
                        .kind = .reply,
                        .status = .corrupt_block,
                        .req_id = f.req_id,
                    }, &.{}, out);
                    return .{ .reply_to_user = n };
                };
                const n = try encodeFrame(.{
                    .kind = .reply,
                    .status = .ok,
                    .req_id = f.req_id,
                    .hash = f.hash,
                }, &.{}, out);
                return .{ .reply_to_user = n };
            },
            .fetch_block => {
                if (self.cache.get(f.hash, now_ms)) |bytes| {
                    self.cache_hits += 1;
                    const n = try encodeFrame(.{
                        .kind = .reply,
                        .status = .ok_cache_hit,
                        .req_id = f.req_id,
                        .hash = f.hash,
                    }, bytes, out);
                    return .{ .reply_to_user = n };
                }
                const n = try encodeFrame(.{
                    .kind = .reply,
                    .status = .not_found,
                    .req_id = f.req_id,
                    .hash = f.hash,
                }, &.{}, out);
                return .{ .reply_to_user = n };
            },
            // 3. Control-plane frames forwarded to VM 3 (Expansion Citadel)
            .register_cluster, .announce_block, .withdraw_block, .locate_block, .service_call => {
                const allowed = switch (f.kind) {
                    .register_cluster, .announce_block, .withdraw_block => f.cluster_id == self.cluster_id and decoded.payload.len == 0,
                    .service_call => for (self.routes) |route| {
                        if (std.mem.eql(u8, route, serviceName(decoded.payload))) break true;
                    } else false,
                    else => decoded.payload.len == 0,
                };
                if (!allowed or self.pending != null or f.req_id == 0 or f.req_id >= 1 << 30) {
                    return .{ .reply_to_user = try encodeFrame(.{ .status = .bad_request, .req_id = f.req_id }, &.{}, out) };
                }
                const n = try encodeFrame(f, decoded.payload, out);
                self.pending = f.req_id;
                self.citadel_forwards += 1;
                return .{ .forward_to_expansion = n };
            },
            .reply => return .none,
        }
    }

    /// Relay a reply from VM 3 (Expansion Citadel) back to VM 1 (User Node).
    pub fn onExpansionReply(self: *GateNode, decoded: DecodedFrame, out: []u8) !usize {
        if (decoded.frame.kind != .reply or self.pending != decoded.frame.req_id) return error.UnexpectedReply;
        const len = try encodeFrame(decoded.frame, decoded.payload, out);
        self.pending = null;
        return len;
    }
};

/// Service payloads carry an exact route followed by an optional NUL and body.
fn serviceName(payload: []const u8) []const u8 {
    return std.mem.sliceTo(payload, 0);
}

pub const Service = struct {
    name: []const u8,
    handle: *const fn (body: []const u8, out: []u8) anyerror!usize,
};

/// VM 3 — Expansion Citadel (Detonation + expansion.Orchestrator + expansion.BlockDirectory).
pub const ExpansionNode = struct {
    allocator: std.mem.Allocator,
    orch: expansion.orchestrator.Orchestrator,
    services: []const Service = &.{},
    clusters_registered: u32 = 0,
    blocks_announced: u32 = 0,
    locates_served: u32 = 0,

    pub fn init(allocator: std.mem.Allocator) ExpansionNode {
        return .{
            .allocator = allocator,
            .orch = expansion.orchestrator.Orchestrator.init(allocator),
        };
    }

    pub fn deinit(self: *ExpansionNode) void {
        self.orch.deinit();
    }

    pub fn onGateFrame(self: *ExpansionNode, decoded: DecodedFrame, out: []u8) !usize {
        const f = decoded.frame;
        if (out.len < header_size) return error.BufferTooSmall;
        const bad = Frame{ .status = .bad_request, .req_id = f.req_id };
        const dir = &self.orch.directory;
        switch (f.kind) {
            .register_cluster => {
                const endpoint = expansion.types.NetEndpoint{ .ip = f.ip, .port = f.port };
                if (f.cluster_id == 0 or !endpoint.isValid()) return encodeFrame(bad, &.{}, out);
                try self.orch.registerCluster(.{
                    .id = f.cluster_id,
                    .region = f.region,
                    .owner = 500,
                    .endpoint = endpoint,
                    .total = .{ .cpu_millis = 4000, .ram_mib = 8192, .disk_gib = 100, .bandwidth_mbps = 1000 },
                    .free = .{ .cpu_millis = 4000, .ram_mib = 8192, .disk_gib = 100, .bandwidth_mbps = 1000 },
                    .reputation = 800,
                });
                self.clusters_registered += 1;
                return encodeFrame(.{ .kind = .reply, .status = .ok, .req_id = f.req_id }, &.{}, out);
            },
            .announce_block => {
                const node = self.orch.clusters.get(f.cluster_id) orelse return encodeFrame(bad, &.{}, out);
                if (dir.blocks.getPtr(f.hash)) |rec| {
                    if (rec.visibility != .public_global) return encodeFrame(bad, &.{}, out);
                    try dir.confirmReplica(f.hash, node.id);
                } else try dir.registerBlock(f.hash, max_payload_size, node.owner, node.region, node.id, .public_global, 1);
                self.blocks_announced += 1;
                return encodeFrame(.{ .kind = .reply, .status = .ok, .req_id = f.req_id, .hash = f.hash }, &.{}, out);
            },
            .withdraw_block => {
                if (!self.orch.clusters.contains(f.cluster_id)) return encodeFrame(bad, &.{}, out);
                if (dir.blocks.getPtr(f.hash)) |rec| {
                    if (rec.visibility != .public_global) return encodeFrame(bad, &.{}, out);
                    try dir.withdrawReplica(f.hash, f.cluster_id);
                }
                return encodeFrame(.{ .req_id = f.req_id }, &.{}, out);
            },
            .service_call => {
                const name = serviceName(decoded.payload);
                const body = decoded.payload[@min(name.len + 1, decoded.payload.len)..];
                const result = out[header_size..@min(max_frame_size, out.len)];
                const sources = std.mem.eql(u8, name, "inventory.sources");
                const blocks = std.mem.eql(u8, name, "inventory.blocks");
                const len = if (sources or blocks) blk: {
                    if (sources) {
                        if (dir.blocks.getPtr(f.hash)) |record| {
                            if (record.visibility != .public_global) return encodeFrame(bad, &.{}, out);
                        }
                    }
                    if (body.len != 0 and body.len != 4) return encodeFrame(bad, &.{}, out);
                    const offset = if (body.len == 4) std.mem.readInt(u32, body[0..4], .little) else 0;
                    var list = Inventory{ .bytes = result };
                    if (dir.public_replicas) |tree| {
                        var key: [33]u8 = undefined;
                        key[0] = if (sources) 1 else 2;
                        if (sources) {
                            @memcpy(key[1..33], &f.hash);
                        } else {
                            std.mem.writeInt(u64, key[1..9], f.cluster_id, .big);
                        }
                        _ = try tree.scan(.{
                            .keys = .{ .prefix = key[0..if (sources) @as(usize, 33) else 9] },
                            .limit = if (sources) result.len / 8 else result.len / 32,
                            .offset = offset,
                        }, &list, Inventory.visit);
                    }
                    break :blk list.used;
                } else for (self.services) |service| {
                    if (std.mem.eql(u8, name, service.name)) break service.handle(body, result) catch return encodeFrame(bad, &.{}, out);
                } else return encodeFrame(bad, &.{}, out);
                if (len > result.len) return encodeFrame(bad, &.{}, out);
                _ = try encodeFrame(.{ .req_id = f.req_id, .hash = f.hash }, &.{}, out);
                std.mem.writeInt(u32, out[28..32], @intCast(len), .little);
                return header_size + len;
            },
            .locate_block => {
                if (dir.blocks.getPtr(f.hash)) |rec| {
                    if (rec.visibility != .public_global) return encodeFrame(bad, &.{}, out);
                }
                var sources: std.ArrayList(expansion.storage.BlockSource) = .empty;
                defer sources.deinit(self.allocator);
                dir.locateSources(f.hash, f.region, &self.orch.clusters, &sources) catch {
                    return encodeFrame(.{ .kind = .reply, .status = .not_found, .req_id = f.req_id, .hash = f.hash }, &.{}, out);
                };
                if (sources.items.len == 0) {
                    return encodeFrame(.{ .kind = .reply, .status = .not_found, .req_id = f.req_id, .hash = f.hash }, &.{}, out);
                }
                const best = sources.items[0];
                self.locates_served += 1;
                return encodeFrame(.{
                    .kind = .reply,
                    .status = .ok_citadel_hit,
                    .req_id = f.req_id,
                    .cluster_id = @intCast(best.cluster_id),
                    .ip = best.endpoint.ip,
                    .port = best.endpoint.port,
                    .region = best.region,
                    .hash = f.hash,
                }, &.{}, out);
            },
            else => return encodeFrame(.{ .kind = .reply, .status = .bad_request, .req_id = f.req_id }, &.{}, out),
        }
    }
};

const Inventory = struct {
    bytes: []u8,
    used: usize = 0,

    fn visit(ctx: ?*anyopaque, _: behemoth.KV.Route, key: []const u8, _: []const u8) behemoth.Error!bool {
        const self: *Inventory = @ptrCast(@alignCast(ctx.?));
        if (key.len != 41) return error.BadFormat;
        if (key[0] == 1) {
            std.mem.writeInt(u64, self.bytes[self.used..][0..8], std.mem.readInt(u64, key[33..41], .big), .little);
            self.used += 8;
        } else if (key[0] == 2) {
            @memcpy(self.bytes[self.used..][0..32], key[9..41]);
            self.used += 32;
        } else return error.BadFormat;
        return true;
    }
};

test "3-node User <-> Membrane Gate <-> Expansion Citadel contour state machine" {
    const allocator = std.testing.allocator;
    var user = UserNode.init();
    var gate = try GateNode.init(allocator);
    defer gate.deinit();
    var exp = ExpansionNode.init(allocator);
    defer exp.deinit();

    var wire_a: [max_frame_size]u8 = undefined;
    var wire_b: [max_frame_size]u8 = undefined;
    var wire_c: [max_frame_size]u8 = undefined;

    while (!user.isDone()) {
        const len_u = (try user.nextOutbound(&wire_a)) orelse return error.TestStalled;
        const dec_u = (try decodeFrame(wire_a[0..len_u])).?;
        switch (try gate.onUserFrame(dec_u, &wire_b, 1000)) {
            .reply_to_user => |len_r| {
                const dec_r = (try decodeFrame(wire_b[0..len_r])).?;
                try user.onReply(dec_r);
            },
            .forward_to_expansion => |len_e| {
                const dec_e = (try decodeFrame(wire_b[0..len_e])).?;
                const len_er = try exp.onGateFrame(dec_e, &wire_c);
                const dec_er = (try decodeFrame(wire_c[0..len_er])).?;
                const len_gr = try gate.onExpansionReply(dec_er, &wire_b);
                const dec_gr = (try decodeFrame(wire_b[0..len_gr])).?;
                try user.onReply(dec_gr);
            },
            .none => return error.TestUnexpectedResult,
        }
    }

    try std.testing.expectEqual(@as(u32, 1), gate.denied_auth);
    try std.testing.expectEqual(@as(u32, 1), gate.cache_hits);
    try std.testing.expectEqual(@as(u32, 4), gate.citadel_forwards);
    try std.testing.expectEqual(@as(u32, 1), exp.clusters_registered);
    try std.testing.expectEqual(@as(u32, 1), exp.blocks_announced);
    try std.testing.expectEqual(@as(u32, 1), exp.locates_served);
    const query = DecodedFrame{
        .frame = .{ .kind = .service_call, .req_id = 8, .auth_tag = valid_auth_tag, .cluster_id = 101 },
        .payload = "inventory.blocks",
        .consumed = 0,
    };
    const sent = (try gate.onUserFrame(query, &wire_a, 1001)).forward_to_expansion;
    const reply = try exp.onGateFrame((try decodeFrame(wire_a[0..sent])).?, &wire_b);
    const len = try gate.onExpansionReply((try decodeFrame(wire_b[0..reply])).?, &wire_c);
    try std.testing.expectEqualSlices(u8, &user.local_hash, (try decodeFrame(wire_c[0..len])).?.payload);
    try std.testing.expect(user.verified_sha256);
    try std.testing.expectEqualSlices(u8, &.{ 10, 44, 0, 1 }, &user.donor_ip);
    try std.testing.expectEqual(@as(u16, 4434), user.donor_port);
}

test "Gate scopes node writes and correlates replies from allowlisted Expansion services" {
    var gate = try GateNode.init(std.testing.allocator);
    defer gate.deinit();
    var exp = ExpansionNode.init(std.testing.allocator);
    defer exp.deinit();
    const Handler = struct {
        fn handle(body: []const u8, out: []u8) !usize {
            return (try std.fmt.bufPrint(out, "received {s}", .{body})).len;
        }
    };
    exp.services = &.{.{ .name = "github.event", .handle = Handler.handle }};
    var request = DecodedFrame{
        .frame = .{ .kind = .service_call, .req_id = 42, .auth_tag = valid_auth_tag },
        .payload = "github.event\x00push",
        .consumed = 0,
    };
    var a: [max_frame_size]u8 = undefined;
    var b: [max_frame_size]u8 = undefined;
    try std.testing.expect((try gate.onUserFrame(request, &a, 100)) == .reply_to_user);
    gate.routes = &.{"github.event"};
    const sent = (try gate.onUserFrame(request, &a, 101)).forward_to_expansion;
    const response = try exp.onGateFrame((try decodeFrame(a[0..sent])).?, &b);
    var reply = (try decodeFrame(b[0..response])).?;
    reply.frame.req_id = 41;
    try std.testing.expectError(error.UnexpectedReply, gate.onExpansionReply(reply, &a));
    reply.frame.req_id = 42;
    const len = try gate.onExpansionReply(reply, &a);
    try std.testing.expectEqualStrings("received push", (try decodeFrame(a[0..len])).?.payload);
    request.frame.kind = .announce_block;
    request.frame.cluster_id = 999;
    request.payload = &.{};
    try std.testing.expect((try gate.onUserFrame(request, &a, 102)) == .reply_to_user);
    try std.testing.expectEqual(1, gate.citadel_forwards);
}
