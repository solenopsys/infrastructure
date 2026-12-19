// DTLS 1.2 for an ICE-nominated pair. Mutual P-256 certificates pinned by SDP.
// One cipher suite, EMS, one SRTP profile, no renegotiation or resumption.
const std = @import("std");
const prf = @import("dtls/tls12_prf.zig");
const rec = @import("dtls/record.zig");
const hs = @import("dtls/handshake.zig");
const Hash = std.crypto.hash.sha2.Sha256;
const Curve = std.crypto.ecc.P256;
const Sign = std.crypto.sign.ecdsa.EcdsaP256Sha256;
const mem = std.mem;
pub const max_write_size = 1200;
pub const ConnectionState = enum { new, connecting, connected, closing, failed, closed };
pub const Role = enum { client, server };
pub const SrtpProfile = struct {
    profile: u16 = 1,
    local_keying_material: [30]u8 = undefined,
    remote_keying_material: [30]u8 = undefined,
};
pub const Identity = struct {
    // Owner keeps DER alive for the lifetime of the peers.
    der: []const u8,
    key: Sign.KeyPair,

    pub fn fromDer(der: []const u8, private: [32]u8) !Identity {
        try Curve.scalar.rejectNonCanonical(private, .big);
        const key = try Sign.KeyPair.fromSecretKey(try Sign.SecretKey.fromBytes(private));
        const parsed = try (std.crypto.Certificate{ .buffer = der, .index = 0 }).parse();
        if (!mem.eql(u8, parsed.pubKey(), &key.public_key.toUncompressedSec1())) return error.WrongIdentity;
        return .{ .der = der, .key = key };
    }
};
const Cursor = struct {
    rest: []const u8,
    fn take(c: *Cursor, n: usize) ![]const u8 {
        if (n > c.rest.len) return error.Truncated;
        const b = c.rest[0..n];
        c.rest = c.rest[n..];
        return b;
    }
    fn int(c: *Cursor, comptime T: type) !T {
        const n = @divExact(@bitSizeOf(T), 8);
        return mem.readInt(T, (try c.take(n))[0..n], .big);
    }
    fn vector(c: *Cursor, comptime T: type) ![]const u8 {
        return c.take(try c.int(T));
    }
    fn end(c: Cursor) !void {
        if (c.rest.len != 0) return error.TrailingData;
    }
};
fn contains(list: []const u8, value: u16) bool {
    if (list.len % 2 != 0) return false;
    var i: usize = 0;
    while (i < list.len) : (i += 2) if (mem.readInt(u16, list[i..][0..2], .big) == value) return true;
    return false;
}
fn digest(b: []const u8) [32]u8 {
    var h: [32]u8 = undefined;
    Hash.hash(b, &h, .{});
    return h;
}
fn header(kind: hs.MessageType, seq: u16, len: usize) [12]u8 {
    var b: [12]u8 = undefined;
    hs.writeHeader(&b, .{ .msg_type = kind, .message_seq = seq, .length = @intCast(len), .fragment_offset = 0, .fragment_length = @intCast(len) });
    return b;
}
const Phase = enum { hello, certificate, server_key, request, done, client_key, verify, finished, established };
const Flight = struct {
    bytes: [6][1240]u8 = undefined,
    sizes: [6]usize = undefined,
    len: usize = 0,
    next: usize = 0,
    retries: u8 = 0,
    deadline: ?i64 = null,
};
pub const Session = struct {
    pub const InitError = error{InvalidIdentity};
    pub const Event = union(enum) { connection_state: ConnectionState, srtp_keying_material: SrtpProfile };
    pub const ReadResult = union(enum) { consumed, app_data: []const u8 };
    random: std.Random,
    identity: Identity,
    peer_pin: ?[32]u8 = null,
    peer_key: ?Sign.PublicKey = null,
    role: ?Role = null,
    connection_state: ConnectionState = .new,
    changed: bool = false,
    material: ?SrtpProfile = null,
    phase: Phase = .hello,
    client: [32]u8 = undefined,
    server: [32]u8 = undefined,
    ephemeral: [32]u8 = undefined,
    public: [65]u8 = undefined,
    shared: [32]u8 = undefined,
    master: [48]u8 = undefined,
    keys: ?prf.KeyMaterial = null,
    transcript: Hash = Hash.init(.{}),
    rx_seq: u16 = 0,
    tx_seq: u16 = 0,
    plain_seq: u48 = 0,
    sealed_seq: u48 = 0,
    ccs: bool = false,
    replay: rec.AntiReplay = .{},
    flight: Flight = .{},
    assembler: hs.Reassembler(4096) = .{},

    pub fn init(r: std.Random, id: Identity) InitError!Session {
        if (id.der.len == 0 or id.der.len > 1080) return error.InvalidIdentity;
        var self = Session{ .random = r, .identity = id };
        r.bytes(&self.client);
        r.bytes(&self.server);
        for (0..16) |_| {
            r.bytes(&self.ephemeral);
            Curve.scalar.rejectNonCanonical(self.ephemeral, .big) catch continue;
            self.public = (Curve.basePoint.mul(self.ephemeral, .big) catch continue).toUncompressedSec1();
            break;
        } else return error.InvalidIdentity;
        return self;
    }
    pub fn deinit(self: *Session) void {
        std.crypto.secureZero(u8, mem.asBytes(self));
    }
    pub fn setPeerFingerprint(self: *Session, pin: *const [32]u8) void {
        if (self.peer_pin) |known| if (!mem.eql(u8, &known, pin)) return self.fail();
        self.peer_pin = pin.*;
    }
    pub fn getFingerprint(self: *const Session, out: *[32]u8) void {
        out.* = digest(self.identity.der);
    }
    pub fn setRole(self: *Session, server: bool) !void {
        const role: Role = if (server) .server else .client;
        if (self.role) |previous| if (previous != role) return error.RoleChanged;
        self.role = role;
    }
    fn state(self: *Session, new: ConnectionState) void {
        self.connection_state = new;
        self.changed = true;
    }
    pub fn fail(self: *Session) void {
        self.flight = .{};
        self.material = null;
        self.state(.failed);
    }
    pub fn close(self: *Session) void {
        self.flight = .{};
        self.material = null;
        if (self.connection_state == .connected) {
            self.queue(.ALERT, "\x01\x00", true) catch return self.fail();
            self.state(.closing);
        } else self.state(.closed);
    }
    pub fn pollEvent(self: *Session) ?Event {
        if (self.material) |v| {
            self.material = null;
            return .{ .srtp_keying_material = v };
        }
        if (self.changed) {
            self.changed = false;
            return .{ .connection_state = self.connection_state };
        }
        return null;
    }
    pub fn handleTimeout(self: *Session, now: i64) void {
        if (self.connection_state == .new) {
            if (self.role == null or self.peer_pin == null) return;
            self.state(.connecting);
            self.begin(now);
            if (self.role == .client) self.hello("") catch self.fail();
            return;
        }
        const f = &self.flight;
        if (now < (f.deadline orelse return)) return;
        if (f.retries >= 6) {
            if (self.connection_state == .connected) {
                f.* = .{};
                return;
            }
            return self.fail();
        }
        f.next = 0;
        f.retries += 1;
        f.deadline = now + (@as(i64, 1000) << @intCast(f.retries));
    }
    fn begin(self: *Session, now: i64) void {
        self.flight = .{ .deadline = now + 1000 };
    }
    pub fn pollTransmit(self: *Session, out: []u8) error{WriteFailed}!?[]const u8 {
        const f = &self.flight;
        if (f.next == f.len) {
            if (self.connection_state == .closing) self.state(.closed);
            return null;
        }
        const n = f.sizes[f.next];
        if (n > out.len) return error.WriteFailed;
        @memcpy(out[0..n], f.bytes[f.next][0..n]);
        f.next += 1;
        return out[0..n];
    }
    fn seal(self: *Session, kind: rec.ContentType, data: []const u8, out: []u8) ![]const u8 {
        const k = self.keys orelse return error.NoKeys;
        if (self.sealed_seq == std.math.maxInt(u48) or data.len > max_write_size or out.len < data.len + 37) return error.WriteFailed;
        const client = self.role == .client;
        const result = try rec.protect(out, data, kind, 1, self.sealed_seq, if (client) k.client_write_key else k.server_write_key, if (client) k.client_write_iv else k.server_write_iv);
        self.sealed_seq += 1;
        return result;
    }
    pub fn handleWrite(self: *Session, data: []const u8, out: []u8) error{WriteFailed}!usize {
        if ((self.connection_state != .connected and self.connection_state != .closing) or data.len > max_write_size) return error.WriteFailed;
        var copy: [max_write_size]u8 = undefined;
        @memcpy(copy[0..data.len], data);
        return (self.seal(.APPLICATION_DATA, copy[0..data.len], out) catch return error.WriteFailed).len;
    }
    fn queue(self: *Session, kind: rec.ContentType, data: []const u8, sealed: bool) !void {
        const f = &self.flight;
        if (f.len == f.bytes.len or data.len > 1200) return error.TooLarge;
        const out = &f.bytes[f.len];
        if (sealed) {
            f.sizes[f.len] = (try self.seal(kind, data, out)).len;
        } else {
            f.sizes[f.len] = (try rec.writePlaintext(out, kind, 0, self.plain_seq, data)).len;
            self.plain_seq += 1;
        }
        f.len += 1;
    }
    fn send(self: *Session, kind: hs.MessageType, body: []const u8) !void {
        var msg: [1200]u8 = undefined;
        if (body.len > 1188) return error.TooLarge;
        msg[0..12].* = header(kind, self.tx_seq, body.len);
        @memcpy(msg[12..][0..body.len], body);
        self.tx_seq += 1;
        self.transcript.update(msg[0 .. 12 + body.len]);
        try self.queue(.HANDSHAKE, msg[0 .. 12 + body.len], kind == .FINISHED);
    }
    fn hello(self: *Session, cookie: []const u8) !void {
        const client = self.role == .client;
        const common = "\x00\x0e\x00\x05\x00\x02\x00\x01\x00" ++ "\x00\x17\x00\x00" ++ "\xff\x01\x00\x01\x00";
        const extensions = "\x00\x0a\x00\x04\x00\x02\x00\x17" ++ "\x00\x0b\x00\x02\x01\x00" ++ "\x00\x0d\x00\x04\x00\x02\x04\x03";
        var buf: [512]u8 = undefined;
        var w = std.Io.Writer.fixed(&buf);
        try w.writeAll("\xfe\xfd");
        try w.writeAll(if (client) &self.client else &self.server);
        try w.writeByte(0);
        if (client) {
            try w.writeByte(@intCast(cookie.len));
            try w.writeAll(cookie);
            try w.writeAll("\x00\x02\xc0\x2b\x01\x00");
        } else try w.writeAll("\xc0\x2b\x00");
        try w.writeInt(u16, @intCast(common.len + if (client) @as(usize, extensions.len) else 0), .big);
        try w.writeAll(common);
        if (client) try w.writeAll(extensions);
        try self.send(if (client) .CLIENT_HELLO else .SERVER_HELLO, w.buffered());
    }
    fn parseHello(self: *Session, c: *Cursor) !void {
        const incoming_client = self.role == .server;
        if (try c.int(u16) != 0xfefd) return error.BadVersion;
        const random = try c.take(32);
        _ = try c.vector(u8);
        if (incoming_client) {
            @memcpy(&self.client, random);
            _ = try c.vector(u8);
            if (!contains(try c.vector(u16), 0xc02b) or mem.indexOfScalar(u8, try c.vector(u8), 0) == null) return error.BadCipher;
        } else {
            @memcpy(&self.server, random);
            if (try c.int(u16) != 0xc02b or try c.int(u8) != 0) return error.BadCipher;
        }
        var ext = Cursor{ .rest = try c.vector(u16) };
        var srtp = false;
        var ems = false;
        var sig = !incoming_client;
        var curve = !incoming_client;
        while (ext.rest.len > 0) {
            const typ = try ext.int(u16);
            var value = Cursor{ .rest = try ext.vector(u16) };
            switch (typ) {
                14 => {
                    const profiles = try value.vector(u16);
                    srtp = contains(profiles, 1) and (incoming_client or profiles.len == 2) and (try value.vector(u8)).len == 0;
                    try value.end();
                },
                23 => ems = value.rest.len == 0,
                13 => sig = contains(try value.vector(u16), 0x0403),
                10 => curve = contains(try value.vector(u16), 23),
                else => {},
            }
        }
        if (!srtp or !ems or !sig or !curve) return error.UnsupportedProfile;
    }
    fn certificate(self: *Session) !void {
        var buf: [1086]u8 = undefined;
        const der = self.identity.der;
        mem.writeInt(u24, buf[0..3], @intCast(der.len + 3), .big);
        mem.writeInt(u24, buf[3..6], @intCast(der.len), .big);
        @memcpy(buf[6..][0..der.len], der);
        try self.send(.CERTIFICATE, buf[0 .. 6 + der.len]);
    }
    fn pin(self: *Session, c: *Cursor) !void {
        var chain = Cursor{ .rest = try c.vector(u24) };
        const der = try chain.vector(u24);
        const expected = self.peer_pin orelse return error.Unpinned;
        if (!mem.eql(u8, &expected, &digest(der))) return error.WrongCertificate;
        const parsed = try (std.crypto.Certificate{ .buffer = der, .index = 0 }).parse();
        self.peer_key = try Sign.PublicKey.fromSec1(parsed.pubKey());
    }
    fn exchange(self: *Session, c: *Cursor) !void {
        const point = try Curve.fromSec1(try c.vector(u8));
        const shared = (try point.mul(self.ephemeral, .big)).toUncompressedSec1();
        self.shared = shared[1..33].*;
    }
    fn hash(self: *Session) [32]u8 {
        var h = self.transcript;
        var d: [32]u8 = undefined;
        h.final(&d);
        return d;
    }
    fn signedHash(self: *Session, params: []const u8) [32]u8 {
        var h = Hash.init(.{});
        h.update(&self.client);
        h.update(&self.server);
        h.update(params);
        var d: [32]u8 = undefined;
        h.final(&d);
        return d;
    }
    fn sign(self: *Session, params: []const u8) !void {
        const server = self.role == .server;
        const sig = try self.identity.key.signPrehashed(if (server) self.signedHash(params) else self.hash(), null);
        var der: [Sign.Signature.der_encoded_length_max]u8 = undefined;
        const bytes = sig.toDer(&der);
        var buf: [160]u8 = undefined;
        var w = std.Io.Writer.fixed(&buf);
        try w.writeAll(params);
        try w.writeInt(u16, 0x0403, .big);
        try w.writeInt(u16, @intCast(bytes.len), .big);
        try w.writeAll(bytes);
        try self.send(if (server) .SERVER_KEY_EXCHANGE else .CERTIFICATE_VERIFY, w.buffered());
    }
    fn verify(self: *Session, c: *Cursor, h: [32]u8) !void {
        if (try c.int(u16) != 0x0403) return error.BadAlgorithm;
        const signature = try Sign.Signature.fromDer(try c.vector(u16));
        try signature.verifyPrehashed(h, self.peer_key orelse return error.NoCertificate);
    }
    fn derive(self: *Session) void {
        prf.prf(&self.master, &self.shared, "extended master secret", &self.hash());
        self.keys = prf.keyMaterial(self.master, self.client, self.server);
        std.crypto.secureZero(u8, &self.shared);
        std.crypto.secureZero(u8, &self.ephemeral);
    }
    fn finish(self: *Session) !void {
        try self.queue(.CHANGE_CIPHER_SPEC, "\x01", false);
        const proof = prf.finishedFromHash(self.master, if (self.role == .client) "client finished" else "server finished", self.hash());
        try self.send(.FINISHED, &proof);
    }
    fn connected(self: *Session) !void {
        var b: [60]u8 = undefined;
        defer std.crypto.secureZero(u8, &b);
        const seed = self.client ++ self.server;
        prf.prf(&b, &self.master, "EXTRACTOR-dtls_srtp", &seed);
        const client = b[0..16].* ++ b[32..46].*;
        const server = b[16..32].* ++ b[46..60].*;
        self.material = .{ .local_keying_material = if (self.role == .client) client else server, .remote_keying_material = if (self.role == .client) server else client };
        self.phase = .established;
        self.state(.connected);
    }
    fn receive(self: *Session, kind: hs.MessageType, body: []const u8, now: i64) !void {
        const server = self.role == .server;
        var c = Cursor{ .rest = body };
        if (!server and self.phase == .hello and kind == .HELLO_VERIFY_REQUEST and self.rx_seq == 0) {
            _ = try c.take(2);
            const cookie = try c.vector(u8);
            try c.end();
            self.transcript = Hash.init(.{});
            self.rx_seq += 1;
            self.begin(now);
            return self.hello(cookie);
        }
        const expected: hs.MessageType = switch (self.phase) {
            .hello => if (server) .CLIENT_HELLO else .SERVER_HELLO,
            .certificate => .CERTIFICATE,
            .server_key => .SERVER_KEY_EXCHANGE,
            .request => .CERTIFICATE_REQUEST,
            .done => .SERVER_HELLO_DONE,
            .client_key => .CLIENT_KEY_EXCHANGE,
            .verify => .CERTIFICATE_VERIFY,
            .finished => .FINISHED,
            .established => return,
        };
        if (kind != expected) return error.UnexpectedMessage;
        switch (self.phase) {
            .hello => try self.parseHello(&c),
            .certificate => try self.pin(&c),
            .server_key => {
                if (try c.int(u8) != 3 or try c.int(u16) != 23) return error.BadCurve;
                try self.exchange(&c);
                try self.verify(&c, self.signedHash(body[0 .. body.len - c.rest.len]));
            },
            .request => {
                if (mem.indexOfScalar(u8, try c.vector(u8), 64) == null or !contains(try c.vector(u16), 0x0403)) return error.BadRequest;
                _ = try c.vector(u16);
            },
            .client_key => try self.exchange(&c),
            .verify => try self.verify(&c, self.hash()),
            .finished => {
                const proof = prf.finishedFromHash(self.master, if (server) "client finished" else "server finished", self.hash());
                if (!std.crypto.timing_safe.eql([12]u8, proof, (try c.take(12))[0..12].*)) return error.BadFinished;
            },
            else => {},
        }
        try c.end();
        self.transcript.update(&header(kind, self.rx_seq, body.len));
        self.transcript.update(body);
        self.rx_seq += 1;
        switch (self.phase) {
            .hello => {
                self.phase = .certificate;
                if (server) {
                    self.begin(now);
                    try self.hello("");
                    try self.certificate();
                    const params = [_]u8{ 3, 0, 23, 65 } ++ self.public;
                    try self.sign(&params);
                    try self.send(.CERTIFICATE_REQUEST, "\x01\x40\x00\x02\x04\x03\x00\x00");
                    try self.send(.SERVER_HELLO_DONE, "");
                }
            },
            .certificate => self.phase = if (server) .client_key else .server_key,
            .server_key => self.phase = .request,
            .request => self.phase = .done,
            .done => {
                self.begin(now);
                try self.certificate();
                const params = [_]u8{65} ++ self.public;
                try self.send(.CLIENT_KEY_EXCHANGE, &params);
                self.derive();
                try self.sign("");
                try self.finish();
                self.phase = .finished;
            },
            .client_key => {
                self.derive();
                self.phase = .verify;
            },
            .verify => self.phase = .finished,
            .finished => {
                if (server) {
                    self.begin(now);
                    try self.finish();
                } else self.flight = .{};
                try self.connected();
            },
            .established => {},
        }
    }
    pub fn handleRead(self: *Session, data: []const u8, now: i64, out: []u8) !ReadResult {
        if (self.connection_state == .new) self.handleTimeout(now);
        if (self.connection_state != .connecting and self.connection_state != .connected) return .consumed;
        var records = rec.RecordIterator{ .datagram = data };
        while (try records.next()) |raw| {
            const h = try rec.parseHeader(raw);
            if (h.version != 0xfefd and !(h.epoch == 0 and h.version == 0xfeff)) continue;
            var body = raw[13..];
            if (h.epoch == 1) {
                const keys = self.keys orelse continue;
                if (!self.ccs or !self.replay.isNew(h.sequence_number) or body.len > out.len + 24) continue;
                const server = self.role == .server;
                const opened = rec.deprotect(out, raw, if (server) keys.client_write_key else keys.server_write_key, if (server) keys.client_write_iv else keys.server_write_iv) catch continue;
                self.replay.accept(h.sequence_number);
                body = opened.data;
                if (h.content_type == .ALERT) {
                    self.flight = .{};
                    self.state(.closed);
                    return .consumed;
                }
                if (h.content_type == .APPLICATION_DATA and self.connection_state == .connected) {
                    self.flight = .{};
                    return .{ .app_data = body };
                }
            } else if (h.epoch != 0 or self.connection_state == .connected) continue;
            if (h.content_type == .CHANGE_CIPHER_SPEC and h.epoch == 0 and self.phase == .finished and mem.eql(u8, body, "\x01")) {
                self.ccs = true;
                continue;
            }
            if (h.content_type != .HANDSHAKE or self.phase == .established) continue;
            var it = hs.FragmentIterator{ .body = body };
            while (try it.next()) |frag| {
                if (frag.header.message_seq != self.rx_seq or (h.epoch == 1) != (frag.header.msg_type == .FINISHED)) continue;
                try self.assembler.accept(frag);
                if (self.assembler.message()) |msg| {
                    defer self.assembler.reset();
                    self.receive(frag.header.msg_type, msg, now) catch {
                        self.fail();
                        return .consumed;
                    };
                }
            }
        }
        return .consumed;
    }
};
