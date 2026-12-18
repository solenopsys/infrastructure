//! Deterministic security transitions. No clocks, random generation or
//! secret material in apply. All replicas must pin the same cluster.
const std = @import("std");
const sec = @import("rutineset").security;
const kv = @import("replicated_kv.zig");
pub const prefix = "\x00security/v1/";
const version_key = prefix ++ "version";
pub const Action = enum(u8) { join = 1, leave, grant, revoke, update_key, rotate_key };
pub const Version = struct { sequence: u64 = 0, epoch: u64 = 1 };

/// subject is the stable identity. value is the public key for JOIN/UPDATE,
/// or the signed Access hash for GRANT/REVOKE. JOIN also binds membership.
pub const Change = struct {
    action: Action,
    sequence: u64,
    subject: sec.Identity = @splat(0),
    value: sec.Key = @splat(0),
    membership: sec.Key = @splat(0),

    pub const Packet = [3 + 8 + 32 + 1 + 8 + 96 + 64]u8;
    pub fn packet(c: Change, cluster: sec.Identity, signer: sec.PrivateKey) !Packet {
        const body = "REVSEC01".* ++ cluster ++ [1]u8{@backingInt(c.action)} ++ sec.be(c.sequence) ++ c.subject ++ c.value ++ c.membership;
        return [3]u8{ @backingInt(kv.Command.security), 8, 0 } ++ body ++ (try signer.sign(&body, null)).toBytes();
    }
};

fn read(state: *kv.State, key: []const u8, comptime size: usize) !?[size]u8 {
    const allocator = state.volume.allocator;
    const bytes = (try state.kv.get(allocator, key)) orelse return null;
    defer allocator.free(bytes);
    if (bytes.len != size) return error.InvalidSecurityState;
    return bytes[0..size].*;
}
fn versionRaw(state: *kv.State) !Version {
    const data = (try read(state, version_key, 16)) orelse return .{};
    return .{ .sequence = std.mem.readInt(u64, data[0..8], .big), .epoch = std.mem.readInt(u64, data[8..], .big) };
}
pub fn version(state: *kv.State) !Version {
    if (state.trust == null or state.operation() < state.required) return error.Isolated;
    return versionRaw(state);
}
const members = prefix ++ "member/";
const grants = prefix ++ "grant/";
pub fn member(state: *kv.State, id: sec.Identity) !?sec.Principal {
    _ = try version(state);
    const record = (try read(state, &(members.* ++ id), 72)) orelse return null;
    return .{ .id = id, .key = record[0..32].* };
}
pub fn active(state: *kv.State, id: sec.Identity, access: sec.Key) !?sec.Key {
    _ = try version(state);
    const record = (try read(state, &(members.* ++ id), 72)) orelse return null;
    const generation = (try read(state, &(grants.* ++ id ++ access), 8)) orelse return null;
    return if (std.mem.eql(u8, &generation, record[64..])) access else null;
}

/// Invalid or stale signed commands commit as no-ops. Clients check sequence
/// and resulting state after commit. Batch publication includes the watermark.
pub fn apply(state: *kv.State, payload: []const u8) !void {
    const trust = state.trust orelse return;
    if (payload.len != @sizeOf(Change.Packet) or !std.mem.eql(u8, payload[1..11], "\x08\x00REVSEC01") or !std.mem.eql(u8, payload[11..43], &trust.id)) return;
    const action = std.enums.fromInt(Action, payload[43]) orelse return;
    const sequence = std.mem.readInt(u64, payload[44..52], .big);
    var v = try versionRaw(state);
    if (v.sequence == std.math.maxInt(u64) or sequence != v.sequence + 1 or !sec.verify(trust.key, payload[3..148], payload[148..][0..64].*)) return;
    const id = payload[52..84].*;
    const value = payload[84..116].*;
    const membership = payload[116..148].*;
    const member_key = members.* ++ id;
    const grant_key = grants.* ++ id ++ value;
    const old = try read(state, &member_key, 72);
    var record = value ++ membership ++ sec.be(sequence);
    var key: []const u8 = &member_key;
    var data: ?[]const u8 = &record;
    switch (action) {
        .join => {
            if (old != null or std.mem.allEqual(u8, &membership, 0) or std.mem.allEqual(u8, &value, 0)) return;
        },
        .leave => {
            if (old == null) return;
            data = null;
        },
        .update_key => {
            const prior = old orelse return;
            if (std.mem.allEqual(u8, &value, 0)) return;
            @memcpy(record[32..], prior[32..]);
        },
        .grant, .revoke => {
            if (old == null) return;
            key = &grant_key;
            @memcpy(record[64..], old.?[64..]);
            data = if (action == .grant) record[64..] else null;
        },
        .rotate_key => {},
    }
    if (action == .leave or action == .rotate_key or action == .update_key) {
        if (v.epoch == std.math.maxInt(u64)) return;
        v.epoch += 1;
    }
    const meta = sec.be(sequence) ++ sec.be(v.epoch);
    if (action == .rotate_key) return state.kv.put(version_key, &meta);
    try state.kv.applyBatch(&.{ .{ .key = version_key, .value = &meta }, .{ .key = key, .value = data } });
}

pub fn authorizeRpc(state: *kv.State, challenge: sec.Key, service: []const u8, method: []const u8, request_id: []const u8, payload: []const u8, auth: []const u8, now: u64) !bool {
    const owner = state.trust orelse return false;
    if (auth.len != @sizeOf(sec.Rpc.Proof)) return false;
    var bytes: [168]u8 = undefined;
    _ = std.fmt.hexToBytes(&bytes, auth) catch return false;
    const subject = bytes[0..32].*;
    const principal = (try member(state, subject)) orelse return false;
    const resource = sec.Rpc.resource(service, method);
    const grant = sec.Access{ .issuer = owner.id, .subject = subject, .resource = resource, .operation = 1, .expires = std.mem.readInt(u64, bytes[32..40], .big), .signature = bytes[40..104].* };
    return grant.authorize(owner, subject, resource, 1, now, try active(state, subject, grant.id())) and sec.verify(principal.key, &sec.Rpc.digest(challenge, grant, request_id, payload), bytes[104..].*);
}

/// A single trusted distributor keeps this outside VSR and sends only
/// pairwise ciphertext. Persist it in the operator keystore or rotate on loss.
pub const Distributor = struct {
    epoch: u64 = 0,
    key: sec.Key = @splat(0),
    cluster: ?sec.Principal = null,

    pub fn clear(self: *Distributor) void {
        std.crypto.secureZero(u8, &self.key);
        self.epoch = 0;
        self.cluster = null;
    }
    pub fn deliver(self: *Distributor, io: std.Io, state: *kv.State, session: *sec.Session) ![48]u8 {
        const v = try version(state);
        const pin = state.trust.?;
        if (!std.meta.eql(session.local, pin)) return error.InvalidIdentity;
        const principal = try member(state, session.peer.id);
        try session.check(principal, v.epoch);
        if (self.epoch != v.epoch or self.cluster == null or !std.meta.eql(self.cluster.?, pin)) {
            self.clear();
            errdefer self.clear();
            try io.randomSecure(&self.key);
            self.epoch = v.epoch;
            self.cluster = pin;
        }
        var frame: [48]u8 = undefined;
        try session.send(principal, v.epoch, "cluster-key/v1", &frame, &self.key);
        return frame;
    }
};
