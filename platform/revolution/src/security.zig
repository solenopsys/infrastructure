//! Shared Revolution primitives. All wire integers are big endian.
//! Entropy comes from the host or the platform CSPRNG, never from the clock.
const std = @import("std");
pub const driver = @import("hal/crypto.zig");
pub const Algorithm = driver.Algorithm;
const crypto = std.crypto;
const AE = crypto.aead.aes_gcm_siv.Aes256GcmSiv;
const X = crypto.dh.X25519;
const Kdf = crypto.kdf.hkdf.HkdfSha256;
const Ed = crypto.sign.Ed25519;
pub const PrivateKey = Ed.KeyPair;
pub const PublicKey = [32]u8;
pub const Identity = [32]u8;
pub const Key = [32]u8;
pub const Signature = [64]u8;
pub const hash = driver.hash;
pub fn be(n: u64) [8]u8 {
    var out: [8]u8 = undefined;
    std.mem.writeInt(u64, &out, n, .big);
    return out;
}
pub fn verify(pk: PublicKey, msg: []const u8, signature: Signature) bool {
    const key = Ed.PublicKey.fromBytes(pk) catch return false;
    Ed.Signature.fromBytes(signature).verify(msg, key) catch return false;
    return true;
}

pub const Mode = enum(u8) { cluster = 1, private = 2 };
/// Detached result of a crypto operation. The resource owner decides how
/// to persist these fields. Buddy only gets the transformed bytes.
pub const BlockTag = struct {
    algorithm: Algorithm = .aes256_gcm_siv,
    nonce: [12]u8,
    tag: [16]u8,
    pub const encoded_size = 29;
    pub fn encode(self: BlockTag) [encoded_size]u8 {
        return [1]u8{@backingInt(self.algorithm)} ++ self.nonce ++ self.tag;
    }
    pub fn decode(bytes: []const u8) !BlockTag {
        if (bytes.len != encoded_size) return error.InvalidCryptoMetadata;
        return .{ .algorithm = std.enums.fromInt(Algorithm, bytes[0]) orelse return error.UnsupportedAlgorithm, .nonce = bytes[1..13].*, .tag = bytes[13..29].* };
    }
};

pub const Protection = struct {
    mode: Mode,
    resource: Identity,
    epoch: u64,
    key: Key,

    // Associated data for the cipher only. No bytes are written to the block.
    fn aad(p: *const Protection, size: usize) [56]u8 {
        return "BUDSEC2".* ++ [1]u8{@backingInt(p.mode)} ++ p.resource ++ be(p.epoch) ++ be(size);
    }

    /// The caller holds exclusive ownership of the entire Buddy buffer.
    pub fn encryptBlock(p: *const Protection, bytes: []u8, nonce: [12]u8) !BlockTag {
        return p.encryptWith(driver.preferred(), bytes, nonce);
    }
    /// Nonces must be unique for a given key, including across nodes/reboots.
    pub fn encryptWith(p: *const Protection, algorithm: Algorithm, bytes: []u8, nonce: [12]u8) !BlockTag {
        if (!validSize(bytes.len)) return error.InvalidBlockSize;
        var tag: [16]u8 = undefined;
        driver.encrypt(algorithm, bytes, &tag, &p.aad(bytes.len), nonce, &p.key);
        return .{ .algorithm = algorithm, .nonce = nonce, .tag = tag };
    }

    pub fn decryptBlock(p: *const Protection, bytes: []u8, auth: BlockTag) !void {
        if (!validSize(bytes.len)) return error.InvalidBlockSize;
        try driver.decrypt(auth.algorithm, bytes, auth.tag, &p.aad(bytes.len), auth.nonce, &p.key);
    }

    fn validSize(size: usize) bool {
        return size >= 4096 and size <= 1024 * 1024 and std.math.isPowerOfTwo(size);
    }
};

pub const Principal = struct {
    id: Identity,
    key: PublicKey,
};
pub const Access = struct {
    issuer: Identity,
    subject: Identity,
    resource: Identity,
    operation: u64,
    expires: u64,
    signature: Signature = @splat(0),

    fn digest(a: Access) Key {
        return hash(&("access/v1".* ++ a.issuer ++ a.subject ++ a.resource ++ be(a.operation) ++ be(a.expires)));
    }
    pub fn sign(a: *Access, issuer_key: PrivateKey) !void {
        a.signature = (try issuer_key.sign(&a.digest(), null)).toBytes();
    }
    pub fn id(a: Access) Key {
        return hash(&(a.digest() ++ a.signature));
    }
    /// active must be looked up in the owner's current committed grants.
    pub fn authorize(a: Access, owner: Principal, peer: Identity, resource: Identity, operation: u64, now: u64, active: ?Key) bool {
        const grant = active orelse return false;
        return now < a.expires and operation == a.operation and std.mem.eql(u8, &owner.id, &a.issuer) and
            std.mem.eql(u8, &peer, &a.subject) and std.mem.eql(u8, &resource, &a.resource) and
            std.mem.eql(u8, &grant, &a.id()) and verify(owner.key, &a.digest(), a.signature);
    }
};

pub const Hello = struct {
    principal: Principal,
    nonce: Key,
    ephemeral: Key,
    fn digest(h: Hello) Key {
        return hash(&(h.principal.id ++ h.principal.key ++ h.nonce ++ h.ephemeral));
    }
};
pub const Connect = struct {
    source: Hello,
    target: Hello,
    epoch: u64,
    fn digest(c: Connect) Key {
        return hash(&("connect/x25519/aes256gcmsiv/v1".* ++ c.source.digest() ++ c.target.digest() ++ be(c.epoch)));
    }
};
pub const Role = enum(u8) { source, target };
/// One instance per attempt. Keep the local hello and role across both rounds.
pub const Handshake = struct {
    local: Hello,
    secret: Key,
    role: Role,
    spent: bool = false,

    pub fn init(role: Role, principal: Principal, entropy: [64]u8) Handshake {
        return .{ .local = .{ .principal = principal, .nonce = entropy[0..32].*, .ephemeral = X.recoverPublicKey(entropy[32..].*) }, .secret = entropy[32..].*, .role = role };
    }
    fn transcript(h: Handshake, peer: Hello, epoch: u64) Connect {
        return .{ .source = if (h.role == .source) h.local else peer, .target = if (h.role == .target) h.local else peer, .epoch = epoch };
    }
    pub fn identify(h: *const Handshake, peer: Hello, epoch: u64, key: PrivateKey) !Signature {
        if (h.spent or !std.mem.eql(u8, &key.public_key.toBytes(), &h.local.principal.key)) return error.InvalidIdentity;
        return (try key.sign(&h.transcript(peer, epoch).digest(), null)).toBytes();
    }
    pub fn finish(h: *Handshake, peer: Hello, trusted: Principal, epoch: u64, proof: Signature) !Session {
        if (h.spent) return error.Replay;
        h.spent = true;
        defer crypto.secureZero(u8, &h.secret);
        const digest = h.transcript(peer, epoch).digest();
        if (!std.meta.eql(peer.principal, trusted) or std.mem.eql(u8, &trusted.id, &h.local.principal.id) or !verify(trusted.key, &digest, proof)) return error.InvalidIdentity;
        var shared = try X.scalarmult(h.secret, peer.ephemeral);
        defer crypto.secureZero(u8, &shared);
        var keys: [64]u8 = undefined;
        defer crypto.secureZero(u8, &keys);
        Kdf.expand(&keys, "revolution/session/v1", Kdf.extract(&digest, &shared));
        const tx: usize = if (h.role == .source) 0 else 32;
        return .{ .local = h.local.principal, .peer = trusted, .epoch = epoch, .tx = keys[tx..][0..32].*, .rx = keys[32 - tx ..][0..32].* };
    }
};

/// Ordered channel. Do not copy live sessions. Reconnect after epoch changes.
pub const Session = struct {
    local: Principal,
    peer: Principal,
    epoch: u64,
    tx: Key,
    rx: Key,
    sent: u64 = 0,
    received: u64 = 0,
    closed: bool = false,

    pub fn close(s: *Session) void {
        crypto.secureZero(u8, &s.tx);
        crypto.secureZero(u8, &s.rx);
        s.closed = true;
    }
    pub fn check(s: *const Session, current: ?Principal, epoch: u64) !void {
        if (s.closed or s.epoch != epoch or !std.meta.eql(s.peer, current orelse return error.Revoked)) return error.Revoked;
    }
    pub fn send(s: *Session, current: ?Principal, epoch: u64, context: []const u8, out: []u8, plain: []const u8) !void {
        try s.check(current, epoch);
        if (out.len != plain.len + 16 or s.sent == std.math.maxInt(u64)) return error.InvalidFrame;
        AE.encrypt(out[16..], out[0..16], plain, context, "REV1".* ++ be(s.sent), s.tx);
        s.sent += 1;
    }
    pub fn receive(s: *Session, current: ?Principal, epoch: u64, context: []const u8, plain: []u8, frame: []const u8) !void {
        try s.check(current, epoch);
        if (frame.len != plain.len + 16 or s.received == std.math.maxInt(u64)) return error.InvalidFrame;
        errdefer crypto.secureZero(u8, plain);
        try AE.decrypt(plain, frame[16..], frame[0..16].*, context, "REV1".* ++ be(s.received), s.rx);
        s.received += 1;
    }
};

test "authenticated channel, key delivery, replay, removal and owner authorization" {
    const t = std.testing;
    const a = PrivateKey.generate(t.io);
    const b = PrivateKey.generate(t.io);
    const client = Principal{ .id = hash("client"), .key = a.public_key.toBytes() };
    const owner = Principal{ .id = hash("owner"), .key = b.public_key.toBytes() };
    var left = Handshake.init(.source, client, @splat(1));
    var right = Handshake.init(.target, owner, @splat(2));
    const pa = try left.identify(right.local, 3, a);
    const pb = try right.identify(left.local, 3, b);
    var reboot = Handshake.init(.source, client, @splat(4));
    try t.expectError(error.InvalidIdentity, reboot.finish(right.local, owner, 3, pb));
    var sender = try left.finish(right.local, owner, 3, pb);
    defer sender.close();
    var receiver = try right.finish(left.local, client, 3, pa);
    defer receiver.close();
    try t.expectError(error.Replay, left.finish(right.local, owner, 3, pb));
    var frame: [48]u8 = undefined;
    var plain: Key = undefined;
    const resource = hash("resource");
    try sender.send(owner, 3, &resource, &frame, &hash("secret"));
    try receiver.receive(client, 3, &resource, &plain, &frame);
    try t.expectEqual(hash("secret"), plain);
    try t.expectError(error.AuthenticationFailed, receiver.receive(client, 3, &resource, &plain, &frame));
    try t.expectError(error.Revoked, sender.send(null, 3, &resource, &frame, &plain));
    try t.expectError(error.Revoked, sender.send(owner, 4, &resource, &frame, &plain));
    var access = Access{ .issuer = owner.id, .subject = client.id, .resource = resource, .operation = 7, .expires = 11 };
    try access.sign(b);
    try t.expect(access.authorize(owner, receiver.peer.id, resource, 7, 10, access.id()));
    try t.expect(!access.authorize(owner, client.id, resource, 7, 11, access.id()));
    try t.expect(!access.authorize(owner, client.id, resource, 7, 10, null));
    access.operation = 8;
    try t.expect(!access.authorize(owner, client.id, resource, 8, 10, access.id()));
}

test "in-place Buddy encryption preserves all nine block sizes" {
    const t = std.testing;
    var p = Protection{ .mode = .private, .resource = hash("resource"), .epoch = 3, .key = hash("key") };
    const buffer = try t.allocator.alloc(u8, 1024 * 1024);
    defer t.allocator.free(buffer);
    var size: usize = 4096;
    while (size <= buffer.len) : (size *= 2) {
        const block = buffer[0..size];
        @memset(block, 12);
        const auth = try p.encryptBlock(block, [4]u8{ 1, 2, 3, 4 } ++ be(size));
        try t.expect(!std.mem.allEqual(u8, block, 12));
        try p.decryptBlock(block, auth);
        try t.expect(std.mem.allEqual(u8, block, 12));
    }
    const block = buffer[0..4096];
    const auth = try p.encryptBlock(block, @splat(2));
    block[100] ^= 1;
    try t.expectError(error.AuthenticationFailed, p.decryptBlock(block, auth));
    try t.expect(std.mem.allEqual(u8, block, 0));
    const second = try p.encryptBlock(block, @splat(3));
    p.epoch += 1;
    try t.expectError(error.AuthenticationFailed, p.decryptBlock(block, second));
    try t.expectError(error.InvalidBlockSize, p.encryptBlock(block[0..4095], @splat(4)));
}

test "detached authentication binds resource and mode" {
    const t = std.testing;
    var p = Protection{ .mode = .private, .resource = hash("resource"), .epoch = 3, .key = hash("key") };
    var block: [4096]u8 = @splat(12);
    const auth = try p.encryptBlock(&block, @splat(1));
    p.mode = .cluster;
    try t.expectError(error.AuthenticationFailed, p.decryptBlock(&block, auth));
    const other = try p.encryptBlock(&block, @splat(2));
    p.resource = hash("other");
    try t.expectError(error.AuthenticationFailed, p.decryptBlock(&block, other));
}

/// One challenge per QUIC request. The owner delegates one service method.
pub const Rpc = struct {
    pub const Proof = [336]u8;
    pub fn resource(service: []const u8, method: []const u8) Key {
        return hash(&("gate/method/v1".* ++ hash(service) ++ hash(method)));
    }
    pub fn digest(challenge: Key, access: Access, request_id: []const u8, payload: []const u8) Key {
        return hash(&("gate/request/v1".* ++ challenge ++ access.id() ++ hash(request_id) ++ hash(payload)));
    }
    pub fn prove(key: PrivateKey, challenge: Key, access: Access, request_id: []const u8, payload: []const u8) !Proof {
        const sig = try key.sign(&digest(challenge, access, request_id, payload), null);
        return std.fmt.bytesToHex(access.subject ++ be(access.expires) ++ access.signature ++ sig.toBytes(), .lower);
    }
};

/// Volatile membership. Boot always starts without a key. Accept a key only
/// over this node's fresh session with the pinned cluster signer.
pub const Membership = struct {
    node: Principal,
    cluster: Principal,
    epoch: u64 = 0,
    secret: Key = @splat(0),

    pub fn isolate(self: *Membership) void {
        crypto.secureZero(u8, &self.secret);
        self.epoch = 0;
    }
    pub fn install(self: *Membership, channel: *Session, current: ?Principal, epoch: u64, frame: *const [48]u8) !void {
        self.isolate();
        if (epoch == 0 or !std.meta.eql(self.node, current orelse return error.Revoked) or !std.meta.eql(channel.local, self.node)) return error.Revoked;
        try channel.receive(self.cluster, epoch, "cluster-key/v1", &self.secret, frame);
        self.epoch = epoch;
    }
    pub fn protection(self: *Membership, current: ?Principal, epoch: u64, resource: Identity) !Protection {
        if (self.epoch == 0 or self.epoch != epoch or current == null or !std.meta.eql(self.node, current.?)) {
            self.isolate();
            return error.Revoked;
        }
        return .{ .mode = .cluster, .resource = resource, .epoch = epoch, .key = self.secret };
    }
};

/// RFC 8452 C.2 (empty plaintext) and SHA-256("abc").
pub fn selfTest() bool {
    var key: Key = @splat(0);
    key[0] = 1;
    var nonce: [12]u8 = @splat(0);
    nonce[0] = 3;
    var tag: [16]u8 = undefined;
    var empty: [0]u8 = .{};
    driver.encrypt(.aes256_gcm_siv, &empty, &tag, "", nonce, &key);
    return blockKnownAnswers() and std.mem.eql(u8, &std.fmt.bytesToHex(tag, .lower), "07f5f4169bbf55a8400cd47ea6fd400f") and
        std.mem.eql(u8, &std.fmt.bytesToHex(hash("abc"), .lower), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
}
test "boot cryptographic known answers" {
    try std.testing.expect(selfTest());
}

// Cross-implementation vectors generated with Python cryptography. Exercise
// the actual in-place data path, including its CPU-selected implementation.
fn blockKnownAnswers() bool {
    var key: Key = undefined;
    for (&key, 0..) |*byte, i| byte.* = @intCast(i);
    const p = Protection{ .mode = .private, .resource = @splat(0x33), .epoch = 7, .key = key };
    const nonce = [12]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };
    const Vector = struct { algorithm: Algorithm, digest: []const u8, tag: []const u8 };
    var block: [4096]u8 = @splat(0x55);
    for ([_]Vector{
        .{ .algorithm = .aes256_gcm_siv, .digest = "98061f0852ab0552a92f6b36c3ab4d6909a486f71a0db9815faa4edde921179c", .tag = "b7ca87440b9e5d6440432033372e9370" },
        .{ .algorithm = .chacha20_poly1305, .digest = "c15f6f7e9b5867ae966844253bab3996cea6e62c2f4af8ce32e8deb629daf457", .tag = "67fa49be6f0e293c346c9784c228c81c" },
    }) |v| {
        const auth = p.encryptWith(v.algorithm, &block, nonce) catch return false;
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(hash(&block), .lower), v.digest) or
            !std.mem.eql(u8, &std.fmt.bytesToHex(auth.tag, .lower), v.tag)) return false;
        const stored = BlockTag.decode(&auth.encode()) catch return false;
        p.decryptBlock(&block, stored) catch return false;
        if (!std.mem.allEqual(u8, &block, 0x55)) return false;
    }
    return true;
}

test "unknown, truncated and substituted Buddy algorithm" {
    const t = std.testing;
    const p = Protection{ .mode = .cluster, .resource = @splat(1), .epoch = 3, .key = @splat(2) };
    var block: [4096]u8 = @splat(5);
    const tag = try p.encryptWith(.aes256_gcm_siv, &block, @splat(1));
    var bytes = tag.encode();
    try t.expectEqual(1, bytes[0]);
    try t.expectError(error.InvalidCryptoMetadata, BlockTag.decode(bytes[0..28]));
    bytes[0] = 0xff;
    try t.expectError(error.UnsupportedAlgorithm, BlockTag.decode(&bytes));
    bytes[0] = 2;
    try t.expectError(error.AuthenticationFailed, p.decryptBlock(&block, try BlockTag.decode(&bytes)));
    try t.expect(std.mem.allEqual(u8, &block, 0));
}
