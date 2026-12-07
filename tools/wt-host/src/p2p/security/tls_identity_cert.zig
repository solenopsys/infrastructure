//! WT TLS 1.3 self-signed certificate generator.
//!
//! Produces an X.509 v3 cert with the WT Public Key extension
//! (OID 1.3.6.1.4.1.53594.1.1) per WT specification: tls/tls.md.
//!
//! Round-trip tested against `tls_identity.peerIdFromVerifiedCertificate` in this file.

const std = @import("std");
const peer_id = @import("../primitives/peer_id.zig");
const tls_identity = @import("tls_identity.zig");

const Ed25519 = std.crypto.sign.Ed25519;
const EcdsaP256 = std.crypto.sign.ecdsa.EcdsaP256Sha256;
const Secp256k1 = std.crypto.sign.ecdsa.EcdsaSecp256k1Sha256;
const ArrayList = std.ArrayList(u8);

/// Sign `message` with a secp256k1 key and DER-encode the result with a
/// canonical **low-S** value (`S <= n/2`).
///
/// WT mandates low-S secp256k1 ECDSA signatures to avoid malleability, and
/// verifiers built on libsecp256k1 — notably lantern/c-lean-WT's
/// `secp256k1_ecdsa_verify` — REJECT high-S signatures outright. Zig's
/// `std.crypto` ECDSA does not normalize S, so the WT TLS SignedKey signer
/// must reduce it here, or roughly half of all generated certs fail peer
/// verification against a libsecp256k1 peer. `out` receives the DER bytes.
pub fn signSecp256k1LowSDer(
    kp: Secp256k1.KeyPair,
    message: []const u8,
    out: []u8,
) !usize {
    var sig = try kp.sign(message, null);
    // Normalize S to the lower half of the group order: if S > n-S, use n-S.
    const neg_s = secp256k1OrderMinus(sig.s);
    if (std.mem.order(u8, &sig.s, &neg_s) == .gt) {
        sig.s = neg_s;
    }
    var der_buf: [Secp256k1.Signature.der_encoded_length_max]u8 = undefined;
    const der = sig.toDer(&der_buf);
    if (der.len > out.len) return error.SignBufferTooSmall;
    @memcpy(out[0..der.len], der);
    return der.len;
}

/// secp256k1 group order `n` (big-endian).
const secp256k1_order: [32]u8 = .{
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xfe, 0xba, 0xae, 0xdc, 0xe6, 0xaf, 0x48, 0xa0, 0x3b,
    0xbf, 0xd2, 0x5e, 0x8c, 0xd0, 0x36, 0x41, 0x41,
};

/// Compute `n - s` (big-endian, 256-bit) for `s` in `[1, n-1]`.
fn secp256k1OrderMinus(s: [32]u8) [32]u8 {
    var out: [32]u8 = undefined;
    var borrow: i16 = 0;
    var i: usize = 32;
    while (i > 0) {
        i -= 1;
        var diff: i16 = @as(i16, secp256k1_order[i]) - @as(i16, s[i]) - borrow;
        if (diff < 0) {
            diff += 256;
            borrow = 1;
        } else {
            borrow = 0;
        }
        out[i] = @intCast(diff);
    }
    return out;
}

test "signSecp256k1LowSDer always emits low-S" {
    const order_half = [_]u8{
        0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
        0xff, 0xff, 0xff, 0xff, 0x5d, 0x57, 0x6e, 0x73, 0x57, 0xa4, 0x50, 0x1d,
        0xdf, 0xe9, 0x2f, 0x46, 0x68, 0x1b, 0x20, 0xa0,
    };
    var i: usize = 0;
    while (i < 16) : (i += 1) {
        var seed: [32]u8 = undefined;
        @memset(&seed, @intCast(i + 1));
        const sk = try Secp256k1.SecretKey.fromBytes(seed);
        const kp = try Secp256k1.KeyPair.fromSecretKey(sk);
        var msg: [8]u8 = undefined;
        @memset(&msg, @intCast(i));
        var der_out: [Secp256k1.Signature.der_encoded_length_max]u8 = undefined;
        const n = try signSecp256k1LowSDer(kp, &msg, &der_out);
        // Parse S from DER: 0x30 len 0x02 rlen r 0x02 slen s.
        const der = der_out[0..n];
        var p: usize = 2 + 2 + der[3]; // skip seq hdr, r INTEGER
        try std.testing.expectEqual(@as(u8, 0x02), der[p]);
        const slen = der[p + 1];
        p += 2;
        var s: [32]u8 = @splat(0);
        const raw = der[p .. p + slen];
        // Strip a leading 0x00 sign byte, right-align into 32 bytes.
        const start: usize = if (raw.len == 33 and raw[0] == 0) 1 else 0;
        @memcpy(s[32 - (raw.len - start) ..], raw[start..]);
        try std.testing.expect(std.mem.order(u8, &s, &order_half) != .gt);
    }
}

/// X.509 v3 self-signed DER bytes carrying the WT extension, plus the
/// seed that produced the SubjectPublicKeyInfo.
pub const GeneratedCertificate = struct {
    cert_der: []u8,
    cert_key_seed: [32]u8,

    pub fn deinit(self: *GeneratedCertificate, allocator: std.mem.Allocator) void {
        allocator.free(self.cert_der);
        self.* = undefined;
    }
};

/// Host identity that signs `"wt-p2p-tls-handshake:" || SPKI`. The signer is a
/// callback so the embedder retains custody of the actual secret material.
///
/// The host identity algorithm is independent of the ephemeral certificate
/// key algorithm. This generator currently uses P-256 certificate keys for
/// all host identity variants.
pub const HostIdentityKey = union(enum) {
    ed25519: struct {
        public_key_bytes: [32]u8,
        sign: *const fn (ctx: ?*anyopaque, message: []const u8, out_sig: *[64]u8) anyerror!void,
        sign_ctx: ?*anyopaque,
    },
    /// ECDSA on the NIST P-256 curve (SECG `secp256r1` / OID `prime256v1`).
    /// `public_key_sec1_uncompressed` is the raw 65-byte SEC1 uncompressed
    /// point (`0x04 || X || Y`); this module re-wraps it as PKIX
    /// SubjectPublicKeyInfo before placing it in the WT Cap'n Proto, because
    /// the verifier (`tls_identity.verifyHostKeySignature`'s `.ECDSA` arm)
    /// expects the Cap'n Proto `Data` field to be PKIX SPKI, not raw SEC1.
    /// `sign` must produce a DER-encoded `ECDSA-Sig-Value` SEQUENCE of two
    /// INTEGERs (`r`, `s`) over SHA-256(message); `out_sig` is a scratch buffer
    /// sized to `EcdsaP256Sha256.Signature.der_encoded_length_max` (72 bytes)
    /// and `sign` writes the actual length via `out_sig_len`.
    ecdsa_p256: struct {
        public_key_sec1_uncompressed: [65]u8,
        sign: *const fn (ctx: ?*anyopaque, message: []const u8, out_sig: []u8, out_sig_len: *usize) anyerror!void,
        sign_ctx: ?*anyopaque,
    },
    /// Host identity on secp256k1 (compressed SEC1 public key, 33 bytes).
    secp256k1: struct {
        public_key_sec1_compressed: [33]u8,
        sign: *const fn (ctx: ?*anyopaque, message: []const u8, out_sig: []u8, out_sig_len: *usize) anyerror!void,
        sign_ctx: ?*anyopaque,
    },
};

pub const GenerateOptions = struct {
    host_identity: HostIdentityKey,
    not_before_sec: i64,
    not_after_sec: i64,
    serial: i64 = 1,
    /// 32-byte seed for the ephemeral P-256 certificate keypair. Embedders
    /// normally fill this from `Io.randomSecure` or equivalent before calling.
    cert_key_seed: [32]u8,
};

/// Canonical WT-TLS validity window, matching the reference
/// implementations: reference implementation's `WT-tls` (rcgen) mints
/// `not_before = 1975-01-01`, `not_after = 4096-01-01`; reference uses an
/// equivalently unbounded now-1h .. now+100y span. Both are effectively
/// clock-independent — the WT-TLS spec directs verifiers not to reject
/// on NotBefore/NotAfter, and a fixed wide window is immune to clock skew
/// between peers. Embedders should prefer these over a narrow now-relative
/// window so no verifier rejects on validity.
pub const wt_not_before_sec: i64 = 157_766_400; // 1975-01-01T00:00:00Z
pub const wt_not_after_sec: i64 = 67_090_118_400; // 4096-01-01T00:00:00Z

pub const Error = error{
    InvalidValidityWindow,
    InvalidSerial,
    TimeOutOfRange,
    NotImplemented,
} || std.mem.Allocator.Error || std.Io.Writer.Error;

// ---------------------------------------------------------------------------
// DER emitter (forward-building)
// ---------------------------------------------------------------------------

/// Append a DER length prefix for `len` to `list`.
fn appendDerLength(list: *ArrayList, a: std.mem.Allocator, len: usize) std.mem.Allocator.Error!void {
    if (len < 0x80) {
        try list.append(a, @intCast(len));
        return;
    }
    // Long form: count significant bytes.
    var n: usize = 0;
    var v = len;
    while (v != 0) : (v >>= 8) n += 1;
    try list.append(a, 0x80 | @as(u8, @intCast(n)));
    var i: usize = n;
    while (i > 0) {
        i -= 1;
        try list.append(a, @intCast((len >> @intCast(i * 8)) & 0xff));
    }
}

/// Emit `tag || length || payload`.
fn appendTLV(list: *ArrayList, a: std.mem.Allocator, tag: u8, payload: []const u8) std.mem.Allocator.Error!void {
    try list.append(a, tag);
    try appendDerLength(list, a, payload.len);
    try list.appendSlice(a, payload);
}

/// Wrap `payload` (already built) in `tag || length || payload` to a fresh allocation.
fn dupTLV(allocator: std.mem.Allocator, tag: u8, payload: []const u8) std.mem.Allocator.Error![]u8 {
    var out = ArrayList.empty;
    errdefer out.deinit(allocator);
    try appendTLV(&out, allocator, tag, payload);
    return try out.toOwnedSlice(allocator);
}

/// Encode an unsigned integer as a DER INTEGER payload (positive, minimal,
/// leading 0x00 if MSB set).
fn appendIntegerPayload(list: *ArrayList, a: std.mem.Allocator, value: i64) Error!void {
    if (value < 0) return error.InvalidSerial;
    if (value == 0) {
        try list.append(a, 0);
        return;
    }
    var be: [8]u8 = undefined;
    std.mem.writeInt(u64, &be, @intCast(value), .big);
    // Strip leading zero bytes.
    var start: usize = 0;
    while (start < 7 and be[start] == 0) : (start += 1) {}
    // Prepend 0x00 if MSB set (avoid two's-complement misread).
    if (be[start] & 0x80 != 0) try list.append(a, 0);
    try list.appendSlice(a, be[start..]);
}

/// `INTEGER value` TLV with the leading byte/length emitted.
fn appendInteger(list: *ArrayList, a: std.mem.Allocator, value: i64) Error!void {
    var payload = ArrayList.empty;
    defer payload.deinit(a);
    try appendIntegerPayload(&payload, a, value);
    try appendTLV(list, a, 0x02, payload.items);
}

// ---------------------------------------------------------------------------
// Time encoding: UTCTime for years 1950..2049, else GeneralizedTime.
// ---------------------------------------------------------------------------

const Broken = struct {
    year: u16,
    month: u4, // 1..12
    day: u5, // 1..31
    hour: u5,
    minute: u6,
    second: u6,
};

fn breakDown(epoch_sec: i64) Error!Broken {
    if (epoch_sec < 0) return error.TimeOutOfRange;
    // u47 days * secs_per_day fits in u64 but not i64; bound by max representable EpochSeconds.
    const max_secs: u64 = @as(u64, std.math.maxInt(u47)) * @as(u64, std.time.epoch.secs_per_day);
    if (@as(u64, @intCast(epoch_sec)) > max_secs) return error.TimeOutOfRange;
    const es = std.time.epoch.EpochSeconds{ .secs = @intCast(epoch_sec) };
    const ed = es.getEpochDay();
    const ds = es.getDaySeconds();
    const yd = ed.calculateYearDay();
    const md = yd.calculateMonthDay();
    return .{
        .year = yd.year,
        .month = @intCast(@backingInt(md.month)),
        .day = @as(u5, @intCast(md.day_index)) + 1,
        .hour = ds.getHoursIntoDay(),
        .minute = ds.getMinutesIntoHour(),
        .second = ds.getSecondsIntoMinute(),
    };
}

fn writeTwoDigit(buf: []u8, value: u32) void {
    std.debug.assert(buf.len == 2);
    buf[0] = '0' + @as(u8, @intCast((value / 10) % 10));
    buf[1] = '0' + @as(u8, @intCast(value % 10));
}

fn writeFourDigit(buf: []u8, value: u32) void {
    std.debug.assert(buf.len == 4);
    buf[0] = '0' + @as(u8, @intCast((value / 1000) % 10));
    buf[1] = '0' + @as(u8, @intCast((value / 100) % 10));
    buf[2] = '0' + @as(u8, @intCast((value / 10) % 10));
    buf[3] = '0' + @as(u8, @intCast(value % 10));
}

fn appendTime(list: *ArrayList, a: std.mem.Allocator, epoch_sec: i64) Error!void {
    const b = try breakDown(epoch_sec);
    if (b.year >= 1950 and b.year <= 2049) {
        // UTCTime "YYMMDDHHMMSSZ"
        var tmp: [13]u8 = undefined;
        writeTwoDigit(tmp[0..2], b.year % 100);
        writeTwoDigit(tmp[2..4], b.month);
        writeTwoDigit(tmp[4..6], b.day);
        writeTwoDigit(tmp[6..8], b.hour);
        writeTwoDigit(tmp[8..10], b.minute);
        writeTwoDigit(tmp[10..12], b.second);
        tmp[12] = 'Z';
        try appendTLV(list, a, 0x17, &tmp);
    } else {
        // GeneralizedTime "YYYYMMDDHHMMSSZ"
        if (b.year > 9999) return error.TimeOutOfRange;
        var tmp: [15]u8 = undefined;
        writeFourDigit(tmp[0..4], b.year);
        writeTwoDigit(tmp[4..6], b.month);
        writeTwoDigit(tmp[6..8], b.day);
        writeTwoDigit(tmp[8..10], b.hour);
        writeTwoDigit(tmp[10..12], b.minute);
        writeTwoDigit(tmp[12..14], b.second);
        tmp[14] = 'Z';
        try appendTLV(list, a, 0x18, &tmp);
    }
}

// ---------------------------------------------------------------------------
// Static byte sequences
// ---------------------------------------------------------------------------

/// `AlgorithmIdentifier { OID id-Ed25519 }` (no parameters), full DER TLV.
const ed25519_algid_tlv: [7]u8 = .{
    0x30, 0x05, // SEQUENCE, length 5
    0x06, 0x03, 0x2B, 0x65, 0x70, // OID 1.3.101.112
};

/// `AlgorithmIdentifier { id-ecPublicKey (1.2.840.10045.2.1), prime256v1 (1.2.840.10045.3.1.7) }`
/// per RFC 5480. Used as the SPKI `algorithm` for ECDSA-P-256 cert keys.
const ecdsa_p256_algid_tlv: [21]u8 = .{
    0x30, 0x13, // SEQUENCE 19
    0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01, // OID 1.2.840.10045.2.1
    0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, // OID 1.2.840.10045.3.1.7
};

/// `AlgorithmIdentifier { ecdsa-with-SHA256 (1.2.840.10045.4.3.2) }`. Used as the
/// `signatureAlgorithm` for certs signed with an ECDSA-P-256 key.
const ecdsa_sha256_algid_tlv: [12]u8 = .{
    0x30, 0x0A,
    0x06, 0x08,
    0x2A, 0x86,
    0x48, 0xCE,
    0x3D, 0x04,
    0x03, 0x02,
};

/// Subject/Issuer name with WT OID TLV bytes embedded in the org PrintableString (trap for #120 tests).
fn appendNameWithOidInPrintable(list: *ArrayList, a: std.mem.Allocator) std.mem.Allocator.Error!void {
    const oid_o_tlv = [_]u8{ 0x06, 0x03, 0x55, 0x04, 0x0A };
    var printable: [10 + tls_identity.extension_oid_tlv.len]u8 = undefined;
    @memcpy(printable[0..10], "wt.network");
    @memcpy(printable[10..], &tls_identity.extension_oid_tlv);

    var atv = ArrayList.empty;
    defer atv.deinit(a);
    try atv.appendSlice(a, &oid_o_tlv);
    try appendTLV(&atv, a, 0x13, printable[0..]);

    const atv_tlv = try dupTLV(a, 0x30, atv.items);
    defer a.free(atv_tlv);
    const set_tlv = try dupTLV(a, 0x31, atv_tlv);
    defer a.free(set_tlv);
    try appendTLV(list, a, 0x30, set_tlv);
}

/// Issuer / subject Name: `SEQUENCE { SET { SEQUENCE { OID 2.5.4.10, PrintableString "wt.network" } } }`.
fn appendNameWtNetwork(list: *ArrayList, a: std.mem.Allocator) std.mem.Allocator.Error!void {
    // AttributeTypeAndValue: OID 2.5.4.10 (organizationName) + PrintableString "wt.network"
    const oid_o_tlv = [_]u8{ 0x06, 0x03, 0x55, 0x04, 0x0A };
    const printable = "wt.network";
    var atv = ArrayList.empty;
    defer atv.deinit(a);
    try atv.appendSlice(a, &oid_o_tlv);
    try appendTLV(&atv, a, 0x13, printable); // PrintableString

    // RDN = SET { ATV }
    const atv_tlv = try dupTLV(a, 0x30, atv.items);
    defer a.free(atv_tlv);
    const set_tlv = try dupTLV(a, 0x31, atv_tlv);
    defer a.free(set_tlv);

    // Name = SEQUENCE { RDN }
    try appendTLV(list, a, 0x30, set_tlv);
}

// ---------------------------------------------------------------------------
// WT public-key record and signed identity extension contents
// ---------------------------------------------------------------------------

/// Encode `PublicKey { Type = ED25519, Data = <pub> }` as Cap'n Proto.
fn encodeEd25519PublicKey(allocator: std.mem.Allocator, pub_bytes: [32]u8) anyerror![]const u8 {
    var pk = peer_id.PublicKey{ .type = .ED25519, .data = &pub_bytes };
    return try pk.encode(allocator);
}

/// Encode `PublicKey { Type = ECDSA, Data = <PKIX SPKI of P-256 pubkey> }` as
/// Cap'n Proto. Per `tls_identity.verifyHostKeySignature`'s `.ECDSA` arm the `Data`
/// field is PKIX `SubjectPublicKeyInfo`, not raw SEC1 — we wrap the SEC1
/// uncompressed point here so the verifier can parse it back.
///
/// Exposed for embedders that need to compute the matching PeerId from a raw
/// ECDSA-P-256 SEC1 host pubkey (cf. `peer_id.PeerId.fromPublicKey`).
/// Encode `PublicKey { Type = SECP256K1, Data = <compressed SEC1> }` as Cap'n Proto.
pub fn encodeSecp256k1PublicKey(allocator: std.mem.Allocator, sec1_compressed: [33]u8) anyerror![]const u8 {
    var pk = peer_id.PublicKey{ .type = .SECP256K1, .data = &sec1_compressed };
    return try pk.encode(allocator);
}

pub fn encodeEcdsaPublicKey(allocator: std.mem.Allocator, sec1_uncompressed: [65]u8) anyerror![]const u8 {
    // Build PKIX SPKI: SEQUENCE { ecdsa_p256_algid, BIT STRING { 0x00 || SEC1 } }
    var bit_payload: [1 + 65]u8 = undefined;
    bit_payload[0] = 0;
    @memcpy(bit_payload[1..], &sec1_uncompressed);

    var spki_inner = ArrayList.empty;
    defer spki_inner.deinit(allocator);
    try spki_inner.appendSlice(allocator, &ecdsa_p256_algid_tlv);
    try appendTLV(&spki_inner, allocator, 0x03, &bit_payload);
    const spki_tlv = try dupTLV(allocator, 0x30, spki_inner.items);
    defer allocator.free(spki_tlv);

    var pk = peer_id.PublicKey{ .type = .ECDSA, .data = spki_tlv };
    return try pk.encode(allocator);
}

/// SubjectPublicKeyInfo SEQUENCE for an Ed25519 cert key (used by verifier tests).
fn appendSpki(list: *ArrayList, a: std.mem.Allocator, pub_bytes: [32]u8) std.mem.Allocator.Error!void {
    // BIT STRING contents: 1 unused-bits octet (0x00) + 32-byte key.
    var bit_payload: [33]u8 = undefined;
    bit_payload[0] = 0;
    @memcpy(bit_payload[1..], &pub_bytes);

    var spki = ArrayList.empty;
    defer spki.deinit(a);
    try spki.appendSlice(a, &ed25519_algid_tlv);
    try appendTLV(&spki, a, 0x03, &bit_payload);

    try appendTLV(list, a, 0x30, spki.items);
}

fn appendSpkiEcdsaP256(list: *ArrayList, a: std.mem.Allocator, sec1_uncompressed: [65]u8) std.mem.Allocator.Error!void {
    var bit_payload: [1 + 65]u8 = undefined;
    bit_payload[0] = 0;
    @memcpy(bit_payload[1..], &sec1_uncompressed);

    var spki = ArrayList.empty;
    defer spki.deinit(a);
    try spki.appendSlice(a, &ecdsa_p256_algid_tlv);
    try appendTLV(&spki, a, 0x03, &bit_payload);

    try appendTLV(list, a, 0x30, spki.items);
}

/// `SignedKey ::= SEQUENCE { publicKey OCTET STRING, signature OCTET STRING }` DER.
fn buildSignedKeyDer(
    allocator: std.mem.Allocator,
    public_key_message: []const u8,
    signature: []const u8,
) std.mem.Allocator.Error![]u8 {
    var inner = ArrayList.empty;
    defer inner.deinit(allocator);
    try appendTLV(&inner, allocator, 0x04, public_key_message);
    try appendTLV(&inner, allocator, 0x04, signature);
    return try dupTLV(allocator, 0x30, inner.items);
}

/// Single extension SEQUENCE: `{ OID 1.3.6.1.4.1.53594.1.1, OCTET STRING <SignedKey-DER> }`.
fn appendWtIdentityExtension(list: *ArrayList, a: std.mem.Allocator, signed_key_der: []const u8) std.mem.Allocator.Error!void {
    var ext = ArrayList.empty;
    defer ext.deinit(a);
    try ext.appendSlice(a, &tls_identity.extension_oid_tlv);
    try appendTLV(&ext, a, 0x04, signed_key_der); // extnValue OCTET STRING
    try appendTLV(list, a, 0x30, ext.items);
}

// ---------------------------------------------------------------------------
// generate()
// ---------------------------------------------------------------------------

/// Build a self-signed WT X.509 v3 certificate. Generates a fresh ephemeral
/// keypair (algorithm matched to the host identity kind), has the embedder's
/// host identity sign the SPKI, and signs the TBSCertificate with the
/// ephemeral key.
pub fn generate(
    allocator: std.mem.Allocator,
    options: GenerateOptions,
) anyerror!GeneratedCertificate {
    if (options.not_before_sec > options.not_after_sec) return error.InvalidValidityWindow;

    return switch (options.host_identity) {
        .ed25519 => |h| try generateEd25519(allocator, options, h),
        .ecdsa_p256 => |h| try generateEcdsaP256(allocator, options, h),
        .secp256k1 => |h| try generateSecp256k1(allocator, options, h),
    };
}

fn generateSecp256k1(
    allocator: std.mem.Allocator,
    options: GenerateOptions,
    host: @FieldType(HostIdentityKey, "secp256k1"),
) anyerror!GeneratedCertificate {
    // Ephemeral cert key is ECDSA-P-256 (WT TLS spec vector 3); host identity stays secp256k1.
    const seed: [32]u8 = options.cert_key_seed;
    const cert_kp = EcdsaP256.KeyPair.generateDeterministic(seed) catch return error.InvalidSerial;
    const cert_pub_sec1 = cert_kp.public_key.toUncompressedSec1();

    var spki_buf = ArrayList.empty;
    defer spki_buf.deinit(allocator);
    try appendSpkiEcdsaP256(&spki_buf, allocator, cert_pub_sec1);
    const spki_tlv = spki_buf.items;

    var sig_msg = ArrayList.empty;
    defer sig_msg.deinit(allocator);
    try sig_msg.appendSlice(allocator, tls_identity.handshake_signature_prefix);
    try sig_msg.appendSlice(allocator, spki_tlv);

    var host_sig_buf: [Secp256k1.Signature.der_encoded_length_max]u8 = undefined;
    var host_sig_len: usize = 0;
    host.sign(host.sign_ctx, sig_msg.items, &host_sig_buf, &host_sig_len) catch return error.NotImplemented;
    if (host_sig_len > host_sig_buf.len) return error.NotImplemented;
    const host_sig = host_sig_buf[0..host_sig_len];

    const host_pub_capnp = try encodeSecp256k1PublicKey(allocator, host.public_key_sec1_compressed);
    defer allocator.free(host_pub_capnp);

    const signed_key_der = try buildSignedKeyDer(allocator, host_pub_capnp, host_sig);
    defer allocator.free(signed_key_der);

    const tbs_tlv = try buildTbsCertificate(allocator, options, spki_tlv, &ecdsa_sha256_algid_tlv, signed_key_der);
    defer allocator.free(tbs_tlv);

    const cert_sig = cert_kp.sign(tbs_tlv, null) catch return error.InvalidSerial;
    var cert_sig_der_buf: [EcdsaP256.Signature.der_encoded_length_max]u8 = undefined;
    const cert_sig_der = cert_sig.toDer(&cert_sig_der_buf);

    var outer = ArrayList.empty;
    defer outer.deinit(allocator);
    try outer.appendSlice(allocator, tbs_tlv);
    try outer.appendSlice(allocator, &ecdsa_sha256_algid_tlv);
    var sig_bit = ArrayList.empty;
    defer sig_bit.deinit(allocator);
    try sig_bit.append(allocator, 0);
    try sig_bit.appendSlice(allocator, cert_sig_der);
    try appendTLV(&outer, allocator, 0x03, sig_bit.items);

    const cert_der = try dupTLV(allocator, 0x30, outer.items);

    return .{
        .cert_der = cert_der,
        .cert_key_seed = seed,
    };
}

fn generateEd25519(
    allocator: std.mem.Allocator,
    options: GenerateOptions,
    host: @FieldType(HostIdentityKey, "ed25519"),
) anyerror!GeneratedCertificate {
    // Cert key is ECDSA-P-256 even though the host identity is Ed25519.
    // RFC 9525 / WT-TLS spec allows ANY cert key algorithm — only the
    // SignedKey extension's `publicKey` field defines the WT host
    // identity. Using ECDSA-P-256 here is what makes the resulting cert
    // compatible with TLS stacks that support the common RSA and ECDSA
    // certificate key algorithms; the WT host key remains independent.
    //
    // The PeerId derivation is unaffected: it depends solely on the
    // Ed25519 host pubkey carried in the SignedKey extension, not on
    // whatever ephemeral key the cert itself is signed by.

    // 1. Ephemeral ECDSA-P-256 cert keypair from the caller-supplied seed.
    //    `generateDeterministic` clamps/decodes the seed as a P-256 scalar.
    const seed: [32]u8 = options.cert_key_seed;
    const cert_kp = EcdsaP256.KeyPair.generateDeterministic(seed) catch return error.InvalidSerial;
    const cert_pub_sec1: [65]u8 = cert_kp.public_key.toUncompressedSec1();

    // 2. Build SPKI for the ECDSA-P-256 ephemeral cert key.
    var spki_buf = ArrayList.empty;
    defer spki_buf.deinit(allocator);
    try appendSpkiEcdsaP256(&spki_buf, allocator, cert_pub_sec1);
    const spki_tlv = spki_buf.items;

    // 3. Ed25519 host signs "wt-p2p-tls-handshake:" || SPKI_TLV.
    var sig_msg = ArrayList.empty;
    defer sig_msg.deinit(allocator);
    try sig_msg.appendSlice(allocator, tls_identity.handshake_signature_prefix);
    try sig_msg.appendSlice(allocator, spki_tlv);

    var host_sig: [64]u8 = undefined;
    host.sign(host.sign_ctx, sig_msg.items, &host_sig) catch return error.NotImplemented;

    // 4. Encode WT PublicKey Cap'n Proto for the Ed25519 host identity.
    //    This is what defines the PeerId on the receiving side.
    const host_pub_capnp = try encodeEd25519PublicKey(allocator, host.public_key_bytes);
    defer allocator.free(host_pub_capnp);

    // 5. Build SignedKey DER and the WT extension.
    const signed_key_der = try buildSignedKeyDer(allocator, host_pub_capnp, &host_sig);
    defer allocator.free(signed_key_der);

    // 6. Assemble TBSCertificate (sigAlgo = ecdsa-with-SHA-256 since the
    //    ephemeral cert key is P-256).
    const tbs_tlv = try buildTbsCertificate(allocator, options, spki_tlv, &ecdsa_sha256_algid_tlv, signed_key_der);
    defer allocator.free(tbs_tlv);

    // 7. Ephemeral P-256 key signs TBSCertificate DER.
    const cert_sig = cert_kp.sign(tbs_tlv, null) catch return error.InvalidSerial;
    var cert_sig_der_buf: [EcdsaP256.Signature.der_encoded_length_max]u8 = undefined;
    const cert_sig_der = cert_sig.toDer(&cert_sig_der_buf);

    // 8. Outer Certificate SEQUENCE = TBSCertificate || sigAlgo || signatureValue.
    var outer = ArrayList.empty;
    defer outer.deinit(allocator);
    try outer.appendSlice(allocator, tbs_tlv);
    try outer.appendSlice(allocator, &ecdsa_sha256_algid_tlv);
    // signatureValue: BIT STRING { 0x00 unused-bits || DER ECDSA-Sig-Value }
    var sig_bit = ArrayList.empty;
    defer sig_bit.deinit(allocator);
    try sig_bit.append(allocator, 0);
    try sig_bit.appendSlice(allocator, cert_sig_der);
    try appendTLV(&outer, allocator, 0x03, sig_bit.items);

    const cert_der = try dupTLV(allocator, 0x30, outer.items);

    return .{
        .cert_der = cert_der,
        .cert_key_seed = seed,
        // ECDSA-P-256 cert key — the host_identity (Ed25519) is reported
        // in the SignedKey extension, separately from the cert key.
    };
}

fn generateEcdsaP256(
    allocator: std.mem.Allocator,
    options: GenerateOptions,
    host: @FieldType(HostIdentityKey, "ecdsa_p256"),
) anyerror!GeneratedCertificate {
    // 1. Ephemeral ECDSA-P-256 cert keypair from the caller-supplied seed.
    //    `generateDeterministic` clamps/decodes the seed as a P-256 scalar.
    const seed: [32]u8 = options.cert_key_seed;
    const cert_kp = EcdsaP256.KeyPair.generateDeterministic(seed) catch return error.InvalidSerial;
    const cert_pub_sec1: [65]u8 = cert_kp.public_key.toUncompressedSec1();

    // 2. Build SPKI exactly.
    var spki_buf = ArrayList.empty;
    defer spki_buf.deinit(allocator);
    try appendSpkiEcdsaP256(&spki_buf, allocator, cert_pub_sec1);
    const spki_tlv = spki_buf.items;

    // 3. Host signs "wt-p2p-tls-handshake:" || SPKI_TLV.
    var sig_msg = ArrayList.empty;
    defer sig_msg.deinit(allocator);
    try sig_msg.appendSlice(allocator, tls_identity.handshake_signature_prefix);
    try sig_msg.appendSlice(allocator, spki_tlv);

    var host_sig_buf: [EcdsaP256.Signature.der_encoded_length_max]u8 = undefined;
    var host_sig_len: usize = 0;
    host.sign(host.sign_ctx, sig_msg.items, &host_sig_buf, &host_sig_len) catch return error.NotImplemented;
    if (host_sig_len > host_sig_buf.len) return error.NotImplemented;
    const host_sig = host_sig_buf[0..host_sig_len];

    // 4. Encode WT PublicKey Cap'n Proto (Data = PKIX SPKI of the host P-256 key).
    const host_pub_capnp = try encodeEcdsaPublicKey(allocator, host.public_key_sec1_uncompressed);
    defer allocator.free(host_pub_capnp);

    // 5. Build SignedKey DER and the WT extension.
    const signed_key_der = try buildSignedKeyDer(allocator, host_pub_capnp, host_sig);
    defer allocator.free(signed_key_der);

    // 6. Assemble TBSCertificate (sigAlgo = ecdsa-with-SHA-256).
    const tbs_tlv = try buildTbsCertificate(allocator, options, spki_tlv, &ecdsa_sha256_algid_tlv, signed_key_der);
    defer allocator.free(tbs_tlv);

    // 7. Ephemeral key signs TBSCertificate DER. ECDSA signature is a DER
    //    SEQUENCE { r INTEGER, s INTEGER } produced by `toDer`.
    const cert_sig = cert_kp.sign(tbs_tlv, null) catch return error.InvalidSerial;
    var cert_sig_der_buf: [EcdsaP256.Signature.der_encoded_length_max]u8 = undefined;
    const cert_sig_der = cert_sig.toDer(&cert_sig_der_buf);

    // 8. Outer Certificate.
    var outer = ArrayList.empty;
    defer outer.deinit(allocator);
    try outer.appendSlice(allocator, tbs_tlv);
    try outer.appendSlice(allocator, &ecdsa_sha256_algid_tlv);
    // signatureValue: BIT STRING { 0x00 unused-bits || DER ECDSA-Sig-Value }
    var sig_bit = ArrayList.empty;
    defer sig_bit.deinit(allocator);
    try sig_bit.append(allocator, 0);
    try sig_bit.appendSlice(allocator, cert_sig_der);
    try appendTLV(&outer, allocator, 0x03, sig_bit.items);

    const cert_der = try dupTLV(allocator, 0x30, outer.items);

    return .{
        .cert_der = cert_der,
        .cert_key_seed = seed,
    };
}

/// Build the TBSCertificate DER (full SEQUENCE TLV). Shared by Ed25519 and
/// ECDSA paths — only the signature `AlgorithmIdentifier` and the SPKI bytes
/// differ. Returned allocation is owned by the caller.
fn buildTbsCertificate(
    allocator: std.mem.Allocator,
    options: GenerateOptions,
    spki_tlv: []const u8,
    sig_algid_tlv: []const u8,
    signed_key_der: ?[]const u8,
) Error![]u8 {
    var tbs = ArrayList.empty;
    defer tbs.deinit(allocator);

    // [0] EXPLICIT Version v3 (INTEGER 2)
    try appendTLV(&tbs, allocator, 0xA0, &[_]u8{ 0x02, 0x01, 0x02 });

    // serialNumber INTEGER
    try appendInteger(&tbs, allocator, options.serial);

    // signature AlgorithmIdentifier
    try tbs.appendSlice(allocator, sig_algid_tlv);

    // issuer Name
    try appendNameWtNetwork(&tbs, allocator);

    // validity SEQUENCE { notBefore, notAfter }
    var validity_payload = ArrayList.empty;
    defer validity_payload.deinit(allocator);
    try appendTime(&validity_payload, allocator, options.not_before_sec);
    try appendTime(&validity_payload, allocator, options.not_after_sec);
    try appendTLV(&tbs, allocator, 0x30, validity_payload.items);

    // subject Name (same as issuer)
    try appendNameWtNetwork(&tbs, allocator);

    // subjectPublicKeyInfo
    try tbs.appendSlice(allocator, spki_tlv);

    if (signed_key_der) |sk| {
        var exts_payload = ArrayList.empty;
        defer exts_payload.deinit(allocator);
        try appendWtIdentityExtension(&exts_payload, allocator, sk);
        const exts_seq = try dupTLV(allocator, 0x30, exts_payload.items);
        defer allocator.free(exts_seq);
        try appendTLV(&tbs, allocator, 0xA3, exts_seq);
    }

    return try dupTLV(allocator, 0x30, tbs.items);
}

// ===========================================================================
// Tests
// ===========================================================================

/// Deterministic per-test seed material via SHA-256(label || line).
fn fillTestSeed(out: *[32]u8, line: u32) void {
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    h.update("tls_identity_cert test seed:");
    var line_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &line_bytes, line, .big);
    h.update(&line_bytes);
    h.final(out);
}

const TestEd25519Signer = struct {
    kp: Ed25519.KeyPair,
    fn sign(ctx: ?*anyopaque, message: []const u8, out_sig: *[64]u8) anyerror!void {
        const self: *TestEd25519Signer = @ptrCast(@alignCast(ctx.?));
        const sig = try self.kp.sign(message, null);
        out_sig.* = sig.toBytes();
    }
};

test "generate produces cert that verifies and round-trips PeerId" {
    const a = std.testing.allocator;

    // 1. Host identity Ed25519 keypair.
    var seed: [32]u8 = undefined;
    fillTestSeed(&seed, @src().line);
    const host_kp = try Ed25519.KeyPair.generateDeterministic(seed);

    var signer = TestEd25519Signer{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    // 3. Generate with 1-day validity centred around a representative `now`.
    const now: i64 = 1_700_000_000;
    var gen = try generate(a, .{
        .host_identity = .{
            .ed25519 = .{
                .public_key_bytes = host_kp.public_key.bytes,
                .sign = TestEd25519Signer.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .serial = 0x12345678,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    // 4. Expected PeerId: derive from WT PublicKey{ED25519, host.pub}.
    var expected_pk = peer_id.PublicKey{
        .type = .ED25519,
        .data = &host_kp.public_key.bytes,
    };
    const expected_id = try peer_id.PeerId.fromPublicKey(a, &expected_pk);

    // 5. Verified peer id from generated cert.
    const got = try tls_identity.peerIdFromVerifiedCertificate(a, gen.cert_der, now);

    var ebuf: [128]u8 = undefined;
    var gbuf: [128]u8 = undefined;
    try std.testing.expectEqualStrings(
        try expected_id.toBase58(&ebuf),
        try got.toBase58(&gbuf),
    );
}

test "generated cert's WT extension parses" {
    const a = std.testing.allocator;
    var seed: [32]u8 = undefined;
    fillTestSeed(&seed, @src().line);
    const host_kp = try Ed25519.KeyPair.generateDeterministic(seed);
    var signer = TestEd25519Signer{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    const now: i64 = 1_700_000_000;
    var gen = try generate(a, .{
        .host_identity = .{
            .ed25519 = .{
                .public_key_bytes = host_kp.public_key.bytes,
                .sign = TestEd25519Signer.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    const ext = try tls_identity.findWtIdentityExtensionExtValue(gen.cert_der);
    const sk = try tls_identity.parseSignedKey(ext);
    try std.testing.expect(sk.public_key_message.len > 0);
    try std.testing.expectEqual(@as(usize, 64), sk.signature.len);
}

test "expired cert fails verification" {
    const a = std.testing.allocator;
    var seed: [32]u8 = undefined;
    fillTestSeed(&seed, @src().line);
    const host_kp = try Ed25519.KeyPair.generateDeterministic(seed);
    var signer = TestEd25519Signer{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    // Validity 2001-2002, both well before any realistic `now`. (We avoid
    // year < 1970 in the encoder, and std's UTCTime parser interprets YY as
    // 20YY unconditionally, so any pre-2000 epoch trips the wrong branch.)
    var gen = try generate(a, .{
        .host_identity = .{
            .ed25519 = .{
                .public_key_bytes = host_kp.public_key.bytes,
                .sign = TestEd25519Signer.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = 978_307_200, // 2001-01-01T00:00:00Z
        .not_after_sec = 1_009_843_200, // 2002-01-01T00:00:00Z
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    const now: i64 = 1_700_000_000;
    try std.testing.expectError(error.CertificateExpired, tls_identity.peerIdFromVerifiedCertificate(a, gen.cert_der, now));
}

test "generated cert: time outside UTCTime range uses GeneralizedTime" {
    const a = std.testing.allocator;
    var seed: [32]u8 = undefined;
    fillTestSeed(&seed, @src().line);
    const host_kp = try Ed25519.KeyPair.generateDeterministic(seed);
    var signer = TestEd25519Signer{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    // notAfter = 2200-01-01 → GeneralizedTime needed.
    const not_after_sec: i64 = 7_258_118_400; // 2200-01-01 00:00:00Z
    const now: i64 = 1_700_000_000;
    var gen = try generate(a, .{
        .host_identity = .{
            .ed25519 = .{
                .public_key_bytes = host_kp.public_key.bytes,
                .sign = TestEd25519Signer.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = not_after_sec,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    // Still verifies at `now`.
    const got = try tls_identity.peerIdFromVerifiedCertificate(a, gen.cert_der, now);
    var b: [128]u8 = undefined;
    _ = try got.toBase58(&b);
}

// ---------------------------------------------------------------------------
// ECDSA-P-256 tests
// ---------------------------------------------------------------------------

const TestEcdsaSigner = struct {
    kp: EcdsaP256.KeyPair,
    fn sign(ctx: ?*anyopaque, message: []const u8, out_sig: []u8, out_sig_len: *usize) anyerror!void {
        const self: *TestEcdsaSigner = @ptrCast(@alignCast(ctx.?));
        const sig = try self.kp.sign(message, null);
        var buf: [EcdsaP256.Signature.der_encoded_length_max]u8 = undefined;
        const der = sig.toDer(&buf);
        if (der.len > out_sig.len) return error.NoSpaceLeft;
        @memcpy(out_sig[0..der.len], der);
        out_sig_len.* = der.len;
    }
};

test "generate ECDSA-P-256 produces cert that verifies and round-trips PeerId" {
    const a = std.testing.allocator;

    var host_seed: [32]u8 = undefined;
    fillTestSeed(&host_seed, @src().line);
    const host_kp = try EcdsaP256.KeyPair.generateDeterministic(host_seed);
    var signer = TestEcdsaSigner{ .kp = host_kp };
    const host_pub_sec1 = host_kp.public_key.toUncompressedSec1();

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    const now: i64 = 1_700_000_000;
    var gen = try generate(a, .{
        .host_identity = .{
            .ecdsa_p256 = .{
                .public_key_sec1_uncompressed = host_pub_sec1,
                .sign = TestEcdsaSigner.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .serial = 0xDEADBEEF,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    // Expected PeerId: built from WT PublicKey { ECDSA, Data = PKIX SPKI }.
    const host_pub_capnp = try encodeEcdsaPublicKey(a, host_pub_sec1);
    defer a.free(host_pub_capnp);
    const reader = try peer_id.PublicKeyReader.init(host_pub_capnp);
    const spki_bytes = reader.getData();
    const owned = try a.dupe(u8, spki_bytes);
    defer a.free(owned);
    var expected_pk = peer_id.PublicKey{ .type = .ECDSA, .data = owned };
    const expected_id = try peer_id.PeerId.fromPublicKey(a, &expected_pk);

    const got = try tls_identity.peerIdFromVerifiedCertificate(a, gen.cert_der, now);

    var ebuf: [128]u8 = undefined;
    var gbuf: [128]u8 = undefined;
    try std.testing.expectEqualStrings(
        try expected_id.toBase58(&ebuf),
        try got.toBase58(&gbuf),
    );
}

test "generated ECDSA cert's WT extension parses" {
    const a = std.testing.allocator;
    var host_seed: [32]u8 = undefined;
    fillTestSeed(&host_seed, @src().line);
    const host_kp = try EcdsaP256.KeyPair.generateDeterministic(host_seed);
    var signer = TestEcdsaSigner{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    const now: i64 = 1_700_000_000;
    var gen = try generate(a, .{
        .host_identity = .{
            .ecdsa_p256 = .{
                .public_key_sec1_uncompressed = host_kp.public_key.toUncompressedSec1(),
                .sign = TestEcdsaSigner.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    const ext = try tls_identity.findWtIdentityExtensionExtValue(gen.cert_der);
    const sk = try tls_identity.parseSignedKey(ext);
    try std.testing.expect(sk.public_key_message.len > 0);
    // ECDSA signatures are DER SEQUENCE; length is variable (~70-72 bytes).
    try std.testing.expect(sk.signature.len > 0);
    try std.testing.expect(sk.signature.len <= EcdsaP256.Signature.der_encoded_length_max);
    try std.testing.expectEqual(@as(u8, 0x30), sk.signature[0]); // DER SEQUENCE
}

// ---------------------------------------------------------------------------
// secp256k1 tests (#127)
// ---------------------------------------------------------------------------

const TestSecp256k1Signer = struct {
    kp: Secp256k1.KeyPair,
    fn sign(ctx: ?*anyopaque, message: []const u8, out_sig: []u8, out_sig_len: *usize) anyerror!void {
        const self: *TestSecp256k1Signer = @ptrCast(@alignCast(ctx.?));
        const sig = try self.kp.sign(message, null);
        var buf: [Secp256k1.Signature.der_encoded_length_max]u8 = undefined;
        const der = sig.toDer(&buf);
        if (der.len > out_sig.len) return error.NoSpaceLeft;
        @memcpy(out_sig[0..der.len], der);
        out_sig_len.* = der.len;
    }
};

test "generate secp256k1 produces cert that verifies and round-trips PeerId" {
    const a = std.testing.allocator;

    var host_seed: [32]u8 = undefined;
    fillTestSeed(&host_seed, @src().line);
    const host_kp = try Secp256k1.KeyPair.generateDeterministic(host_seed);
    var signer = TestSecp256k1Signer{ .kp = host_kp };
    const host_pub = host_kp.public_key.toCompressedSec1();

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    const now: i64 = 1_700_000_000;
    var gen = try generate(a, .{
        .host_identity = .{
            .secp256k1 = .{
                .public_key_sec1_compressed = host_pub,
                .sign = TestSecp256k1Signer.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .serial = 0x534B31,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    const host_pub_capnp = try encodeSecp256k1PublicKey(a, host_pub);
    defer a.free(host_pub_capnp);
    const reader = try peer_id.PublicKeyReader.init(host_pub_capnp);
    const owned = try a.dupe(u8, reader.getData());
    defer a.free(owned);
    var expected_pk = peer_id.PublicKey{ .type = .SECP256K1, .data = owned };
    const expected_id = try peer_id.PeerId.fromPublicKey(a, &expected_pk);

    const got = try tls_identity.peerIdFromVerifiedCertificate(a, gen.cert_der, now);

    var ebuf: [128]u8 = undefined;
    var gbuf: [128]u8 = undefined;
    try std.testing.expectEqualStrings(
        try expected_id.toBase58(&ebuf),
        try got.toBase58(&gbuf),
    );
}

test "generate secp256k1 with canonical WT validity window verifies" {
    const a = std.testing.allocator;

    var host_seed: [32]u8 = undefined;
    fillTestSeed(&host_seed, @src().line);
    const host_kp = try Secp256k1.KeyPair.generateDeterministic(host_seed);
    var signer = TestSecp256k1Signer{ .kp = host_kp };
    const host_pub = host_kp.public_key.toCompressedSec1();

    var cert_seed: [32]u8 = undefined;
    fillTestSeed(&cert_seed, @src().line);

    // Mint with the fixed 1975..4096 window (matches reference implementation/rcgen).
    // notAfter = year 4096 exercises the GeneralizedTime encoding path.
    var gen = try generate(a, .{
        .host_identity = .{
            .secp256k1 = .{
                .public_key_sec1_compressed = host_pub,
                .sign = TestSecp256k1Signer.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = wt_not_before_sec,
        .not_after_sec = wt_not_after_sec,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    // Verifies at any realistic wall clock within the wide window.
    const now: i64 = 1_700_000_000;
    const host_pub_capnp = try encodeSecp256k1PublicKey(a, host_pub);
    defer a.free(host_pub_capnp);
    const reader = try peer_id.PublicKeyReader.init(host_pub_capnp);
    const owned = try a.dupe(u8, reader.getData());
    defer a.free(owned);
    var expected_pk = peer_id.PublicKey{ .type = .SECP256K1, .data = owned };
    const expected_id = try peer_id.PeerId.fromPublicKey(a, &expected_pk);

    const got = try tls_identity.peerIdFromVerifiedCertificate(a, gen.cert_der, now);
    var ebuf: [128]u8 = undefined;
    var gbuf: [128]u8 = undefined;
    try std.testing.expectEqualStrings(
        try expected_id.toBase58(&ebuf),
        try got.toBase58(&gbuf),
    );
}

test "trap cert: WT OID in subject DN only is not an extension" {
    const a = std.testing.allocator;
    var seed: [32]u8 = undefined;
    fillTestSeed(&seed, @src().line);
    const cert_kp = try Ed25519.KeyPair.generateDeterministic(seed);
    const cert_pub = cert_kp.public_key.bytes;

    var spki_buf = ArrayList.empty;
    defer spki_buf.deinit(a);
    try appendSpki(&spki_buf, a, cert_pub);
    const spki_tlv = spki_buf.items;

    const now: i64 = 1_700_000_000;
    var tbs = ArrayList.empty;
    defer tbs.deinit(a);
    try appendTLV(&tbs, a, 0xA0, &[_]u8{ 0x02, 0x01, 0x02 });
    try appendInteger(&tbs, a, 1);
    try tbs.appendSlice(a, &ed25519_algid_tlv);
    try appendNameWithOidInPrintable(&tbs, a);
    var validity_payload = ArrayList.empty;
    defer validity_payload.deinit(a);
    try appendTime(&validity_payload, a, now - 3600);
    try appendTime(&validity_payload, a, now + 86_400);
    try appendTLV(&tbs, a, 0x30, validity_payload.items);
    try appendNameWithOidInPrintable(&tbs, a);
    try tbs.appendSlice(a, spki_tlv);

    const tbs_tlv = try dupTLV(a, 0x30, tbs.items);
    defer a.free(tbs_tlv);

    const cert_sig = try cert_kp.sign(tbs_tlv, null);
    var outer = ArrayList.empty;
    defer outer.deinit(a);
    try outer.appendSlice(a, tbs_tlv);
    try outer.appendSlice(a, &ed25519_algid_tlv);
    var sig_bit_payload: [1 + 64]u8 = undefined;
    sig_bit_payload[0] = 0;
    @memcpy(sig_bit_payload[1..], &cert_sig.toBytes());
    try appendTLV(&outer, a, 0x03, &sig_bit_payload);
    const cert_der = try dupTLV(a, 0x30, outer.items);
    defer a.free(cert_der);

    try std.testing.expect(std.mem.indexOf(u8, cert_der, &tls_identity.extension_oid_tlv) != null);
    try std.testing.expectError(error.MissingWtIdentityExtension, tls_identity.findWtIdentityExtensionExtValue(cert_der));
}
