//! Membrane Gateway RutineSet running on a 1-node (or multi-node) Detonation cluster.
//!
//! Connects the Detonation WT/QUIC transport layer to:
//!   - Boundary admission control (rate limit & auth)
//!   - Behemoth MemoryCache (hot BuddyBlocks served directly from Membrane)
//!   - Internal Membrane XOR-DHT ring routing
//!   - Citadel bridge forwarding approved control-plane commands to Expansion RutineSets
const std = @import("std");
const rt = @import("rutineset");
const behemoth = @import("behemoth");
const expansion = @import("expansion");

pub const isolation: rt.Isolation = .trusted;

/// Membrane service endpoints running as Revolution RutineSets on a Gate cluster.
pub const Service = enum(rt.Endpoint) {
    ingress = 70,
    cache = 71,
    citadel_bridge = 72,
};

pub const Command = enum(u16) {
    /// External client / cluster asks Membrane for a block by short id (maps to BlockHash in cache).
    client_locate_block = 0x700,
    /// External cluster registers itself with the Citadel through Membrane.
    client_register_cluster,
    /// Internal IPC: ingress -> cache lookup.
    cache_lookup,
    /// Internal IPC: cache -> ingress reply.
    cache_reply,
    /// Internal IPC: ingress -> citadel_bridge forward to Expansion.
    bridge_locate_block,
    /// Reply from Membrane back to the caller.
    gate_reply,
};

pub const Status = enum(u32) {
    ok_cache_hit = 0,
    ok_citadel_hit = 1,
    not_found = 2,
    denied_auth = 3,
    denied_rate_limit = 4,
};

pub const RuntimeState = struct {
    /// Shared Expansion state when co-located in integration tests (in production, bridge uses WT/NRPC).
    expansion_state: *expansion.rutines.State,
    /// Real Behemoth MemoryCache backing hot BuddyBlocks on this Gate.
    block_cache: *behemoth.MemoryCache,
    /// Required non-zero auth token tag for control-plane requests.
    required_auth_tag: u32 = 0xA11C_E001,
    max_requests_per_client: u32 = 4,
    now_ms: u64 = 1000,

    // Per-client simple counter table (fixed-size for baremetal/RutineSet compatibility).
    client_ids: [16]u16 = @splat(0),
    client_counts: [16]u32 = @splat(0),
    client_len: usize = 0,

    // Pending caller map so async replies from cache/Expansion return to the right caller.
    pending_caller: [16]rt.Endpoint = @splat(0),
    pending_req_id: [16]u32 = @splat(0),
    pending_block_id: [16]u32 = @splat(0),
    pending_len: usize = 0,

    // Counters for observability and testing.
    cache_hits: u32 = 0,
    citadel_forwards: u32 = 0,
    denied_auth: u32 = 0,
    denied_rate_limit: u32 = 0,

    fn checkAndCountClient(self: *RuntimeState, client: rt.Endpoint) bool {
        for (self.client_ids[0..self.client_len], 0..) |id, i| {
            if (id == client) {
                if (self.client_counts[i] >= self.max_requests_per_client) return false;
                self.client_counts[i] += 1;
                return true;
            }
        }
        if (self.client_len < self.client_ids.len) {
            self.client_ids[self.client_len] = client;
            self.client_counts[self.client_len] = 1;
            self.client_len += 1;
            return true;
        }
        return false;
    }

    fn recordPending(self: *RuntimeState, req_id: u32, caller: rt.Endpoint, block_id: u32) void {
        if (self.pending_len < self.pending_req_id.len) {
            self.pending_req_id[self.pending_len] = req_id;
            self.pending_caller[self.pending_len] = caller;
            self.pending_block_id[self.pending_len] = block_id;
            self.pending_len += 1;
        }
    }

    const PendingEntry = struct { caller: rt.Endpoint, block_id: u32 };

    fn takePending(self: *RuntimeState, req_id: u32) ?PendingEntry {
        for (self.pending_req_id[0..self.pending_len], 0..) |id, i| {
            if (id == req_id) {
                const res: PendingEntry = .{ .caller = self.pending_caller[i], .block_id = self.pending_block_id[i] };
                const last = self.pending_len - 1;
                self.pending_req_id[i] = self.pending_req_id[last];
                self.pending_caller[i] = self.pending_caller[last];
                self.pending_block_id[i] = self.pending_block_id[last];
                self.pending_len = last;
                return res;
            }
        }
        return null;
    }
};

/// Deterministically map a 32-bit IPC block_id to a 32-byte BuddyBlocks Hash key for Behemoth MemoryCache.
pub fn blockIdToHash(block_id: u32) behemoth.Hash {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, block_id, .little);
    return behemoth.MemoryCache.computeHash(&buf);
}

pub const ServiceBundle = struct {
    routines: [3]rt.Routine,

    pub fn init(state: *RuntimeState) ServiceBundle {
        return .{
            .routines = .{
                .{ .endpoint = @backingInt(Service.ingress), .handle = handleIngress, .user_data = state },
                .{ .endpoint = @backingInt(Service.cache), .handle = handleCache, .user_data = state },
                .{ .endpoint = @backingInt(Service.citadel_bridge), .handle = handleCitadelBridge, .user_data = state },
            },
        };
    }

    pub fn sets(self: *const ServiceBundle) [3]rt.RutineSet {
        return .{
            .{ .id = @backingInt(Service.ingress), .autostart = true, .routines = self.routines[0..1] },
            .{ .id = @backingInt(Service.cache), .autostart = true, .routines = self.routines[1..2] },
            .{ .id = @backingInt(Service.citadel_bridge), .autostart = true, .routines = self.routines[2..3] },
        };
    }
};

fn handleIngress(context: rt.Context, message: rt.Message) rt.Error!void {
    const st = context.data(RuntimeState);
    switch (message.kind) {
        @backingInt(Command.client_locate_block) => {
            // 1. Boundary auth check (connection_id carries auth tag).
            if (message.connection_id != st.required_auth_tag) {
                st.denied_auth += 1;
                try context.send(.{
                    .target = message.source,
                    .kind = @backingInt(Command.gate_reply),
                    .request_id = message.request_id,
                    .status = @backingInt(Status.denied_auth),
                });
                return;
            }
            // 2. Per-client rate limit check.
            if (!st.checkAndCountClient(message.source)) {
                st.denied_rate_limit += 1;
                try context.send(.{
                    .target = message.source,
                    .kind = @backingInt(Command.gate_reply),
                    .request_id = message.request_id,
                    .status = @backingInt(Status.denied_rate_limit),
                });
                return;
            }
            // 3. First check Behemoth MemoryCache on this Gate before bothering Citadel!
            st.recordPending(message.request_id, message.source, message.aux);
            try context.send(.{
                .target = @backingInt(Service.cache),
                .kind = @backingInt(Command.cache_lookup),
                .request_id = message.request_id,
                .aux = message.aux,
            });
        },
        @backingInt(Command.cache_reply) => {
            const pending = st.takePending(message.request_id) orelse return;
            if (message.status == @backingInt(Status.ok_cache_hit)) {
                // Request terminates right inside Membrane — 0 Citadel calls!
                st.cache_hits += 1;
                try context.send(.{
                    .target = pending.caller,
                    .kind = @backingInt(Command.gate_reply),
                    .request_id = message.request_id,
                    .status = @backingInt(Status.ok_cache_hit),
                    .aux = message.aux,
                });
            } else {
                // Cache miss -> forward to Citadel bridge (Expansion directory).
                st.recordPending(message.request_id, pending.caller, pending.block_id);
                st.citadel_forwards += 1;
                try context.send(.{
                    .target = @backingInt(Service.citadel_bridge),
                    .kind = @backingInt(Command.bridge_locate_block),
                    .request_id = message.request_id,
                    .aux = pending.block_id,
                });
            }
        },
        @backingInt(Command.gate_reply) => {
            const pending = st.takePending(message.request_id) orelse return;
            try context.send(.{
                .target = pending.caller,
                .kind = @backingInt(Command.gate_reply),
                .request_id = message.request_id,
                .status = message.status,
                .aux = message.aux,
            });
        },
        else => {},
    }
}

fn handleCache(context: rt.Context, message: rt.Message) rt.Error!void {
    const st = context.data(RuntimeState);
    if (message.kind != @backingInt(Command.cache_lookup)) return;

    const hash = blockIdToHash(message.aux);
    if (st.block_cache.get(hash, st.now_ms)) |bytes| {
        try context.send(.{
            .target = @backingInt(Service.ingress),
            .kind = @backingInt(Command.cache_reply),
            .request_id = message.request_id,
            .status = @backingInt(Status.ok_cache_hit),
            .aux = @intCast(bytes.len),
        });
    } else {
        try context.send(.{
            .target = @backingInt(Service.ingress),
            .kind = @backingInt(Command.cache_reply),
            .request_id = message.request_id,
            .status = @backingInt(Status.not_found),
        });
    }
}

fn handleCitadelBridge(context: rt.Context, message: rt.Message) rt.Error!void {
    switch (message.kind) {
        @backingInt(Command.bridge_locate_block) => {
            // Forward approved request to Expansion Directory RutineSet (endpoint 30).
            try context.send(.{
                .target = @backingInt(expansion.rutines.Service.directory),
                .kind = @backingInt(expansion.rutines.Command.locate_block),
                .request_id = message.request_id,
                .aux = message.aux,
            });
        },
        @backingInt(expansion.rutines.Command.block_sources) => {
            const status: Status = if (message.status == @backingInt(expansion.rutines.Result.ok))
                .ok_citadel_hit
            else
                .not_found;
            try context.send(.{
                .target = @backingInt(Service.ingress),
                .kind = @backingInt(Command.gate_reply),
                .request_id = message.request_id,
                .status = @backingInt(status),
                .aux = message.aux,
            });
        },
        else => {},
    }
}

test "Membrane RutineSets filter noise, serve hot BuddyBlocks from Behemoth MemoryCache, and bridge misses to Expansion" {
    const allocator = std.testing.allocator;
    const caller_ep: rt.Endpoint = 95;
    const Probe = struct {
        var last_status: u32 = 99;
        var last_aux: u32 = 0;
        var replies: u32 = 0;
        fn handle(_: rt.Context, msg: rt.Message) rt.Error!void {
            if (msg.kind == @backingInt(Command.gate_reply)) {
                last_status = msg.status;
                last_aux = msg.aux;
                replies += 1;
            }
        }
    };
    Probe.replies = 0;

    var exp_state = expansion.rutines.State{};
    var mem_cache = try behemoth.MemoryCache.init(allocator, 64 * 1024);
    defer mem_cache.deinit();

    // Pre-populate hot block #777 in Behemoth MemoryCache
    const hot_payload = "hot-buddy-block-777";
    try mem_cache.put(blockIdToHash(777), hot_payload, 10_000, 1000);

    var mem_state = RuntimeState{
        .expansion_state = &exp_state,
        .block_cache = &mem_cache,
        .max_requests_per_client = 2,
        .now_ms = 1000,
    };

    const bundle = ServiceBundle.init(&mem_state);
    const mem_sets = bundle.sets();
    const all_sets = [_]rt.RutineSet{expansion.rutines.services[0]} ++ mem_sets ++ [_]rt.RutineSet{.{
        .id = caller_ep,
        .autostart = true,
        .routines = &.{.{ .endpoint = caller_ep, .handle = Probe.handle }},
    }};

    var runtime: rt.Runtime = .{};
    try runtime.init(&all_sets, .trusted, &exp_state);
    const caller_routine = runtime.findRoutine(caller_ep).?;
    const ctx: rt.Context = .{ .runtime = &runtime, .routine = caller_routine };

    // Register cold block #888 in Expansion Directory (cluster 101)
    try ctx.send(.{
        .target = @backingInt(expansion.rutines.Service.directory),
        .kind = @backingInt(expansion.rutines.Command.register_block),
        .aux = 888,
        .connection_id = 101,
    });
    for (0..8) |_| try runtime.tick();

    // 1. Unauthorized request -> dropped at Membrane, 0 Citadel forwards!
    try ctx.send(.{
        .target = @backingInt(Service.ingress),
        .kind = @backingInt(Command.client_locate_block),
        .request_id = 1,
        .aux = 888,
        .connection_id = 0xBAD0_0000,
    });
    for (0..8) |_| try runtime.tick();
    try std.testing.expectEqual(@backingInt(Status.denied_auth), Probe.last_status);
    try std.testing.expectEqual(@as(u32, 0), mem_state.citadel_forwards);

    // 2. Authorized request for hot block #777 -> served from Behemoth MemoryCache, 0 Citadel forwards!
    try ctx.send(.{
        .target = @backingInt(Service.ingress),
        .kind = @backingInt(Command.client_locate_block),
        .request_id = 2,
        .aux = 777,
        .connection_id = mem_state.required_auth_tag,
    });
    for (0..12) |_| try runtime.tick();
    try std.testing.expectEqual(@backingInt(Status.ok_cache_hit), Probe.last_status);
    try std.testing.expectEqual(@as(u32, hot_payload.len), Probe.last_aux);
    try std.testing.expectEqual(@as(u32, 1), mem_state.cache_hits);
    try std.testing.expectEqual(@as(u32, 0), mem_state.citadel_forwards);

    // 3. Authorized request for cold block #888 -> cache miss -> forwarded to Expansion -> cluster 101 returned!
    try ctx.send(.{
        .target = @backingInt(Service.ingress),
        .kind = @backingInt(Command.client_locate_block),
        .request_id = 3,
        .aux = 888,
        .connection_id = mem_state.required_auth_tag,
    });
    for (0..12) |_| try runtime.tick();
    try std.testing.expectEqual(@backingInt(Status.ok_citadel_hit), Probe.last_status);
    try std.testing.expectEqual(@as(u32, 101), Probe.last_aux);
    try std.testing.expectEqual(@as(u32, 1), mem_state.citadel_forwards);

    // 4. 3rd authorized request exceeds max_requests_per_client=2 -> rate-limited at Membrane!
    try ctx.send(.{
        .target = @backingInt(Service.ingress),
        .kind = @backingInt(Command.client_locate_block),
        .request_id = 4,
        .aux = 888,
        .connection_id = mem_state.required_auth_tag,
    });
    for (0..8) |_| try runtime.tick();
    try std.testing.expectEqual(@backingInt(Status.denied_rate_limit), Probe.last_status);
    try std.testing.expectEqual(@as(u32, 1), mem_state.citadel_forwards);
}
