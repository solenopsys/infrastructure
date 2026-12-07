//! WT TLS 1.3 identity helpers: X.509 WT identity extension + PeerId derivation.
//!
//! WT's QUIC adapter uses `quic_application_layer_protocol` and the native TLS
//! 1.3 stack. The extension and signed identity are WT-owned; QUIC/TLS record
//! and handshake parsing stays in WT's existing transport implementation.
//!
//! This module parses WT's private identity extension from a leaf certificate
//! and derives a PeerId from the embedded Cap'n Proto public key.
//!
//! For authenticated handshakes, use [`peerIdFromVerifiedCertificate`]: it enforces a single
//! certificate, self-signature and validity window (`std.crypto.Certificate.verify`), and verifies
//! the host key signature over `handshake_signature_prefix` || SubjectPublicKeyInfo (TLS spec).
//! [`peerIdFromCertificateUnverified`] only parses the extension and derives a PeerId (no crypto proof).

const std = @import("std");
const peer_id = @import("../primitives/peer_id.zig");
const der_reader = @import("../primitives/der.zig");

const X509 = std.crypto.Certificate;

/// WT P2P ALPN identifier for QUIC TLS 1.3.
pub const quic_application_layer_protocol: []const u8 = "wtp2p";

/// Domain separator signed by a WT host identity key.
pub const handshake_signature_prefix: []const u8 = "wt-p2p-tls-handshake:";

/// WT identity extension OID `1.3.6.1.4.1.55555.17.1` contents.
pub const extension_oid_contents: [10]u8 = .{ 0x2B, 0x06, 0x01, 0x04, 0x01, 0x83, 0xB2, 0x03, 0x11, 0x01 };

/// Full DER `OBJECT IDENTIFIER` TLV for [`extension_oid_contents`].
pub const extension_oid_tlv: [12]u8 = .{ 0x06, 0x0A, 0x2B, 0x06, 0x01, 0x04, 0x01, 0x83, 0xB2, 0x03, 0x11, 0x01 };

pub const QuicPeerIdentityError = VerifyPeerCertificateError || error{PeerIdMismatch};

pub const Error = error{
    MissingWtIdentityExtension,
    MalformedExtension,
    MalformedSignedKey,
    InvalidPublicKeyEncoding,
    CertificateTrailingData,
    MalformedSubjectPublicKeyInfo,
    HandshakeMessageTooLong,
    SignedKeySignatureInvalid,
    InvalidHostPublicKeyEncoding,
    UnsupportedHostPublicKeyType,
} || std.mem.Allocator.Error;

/// Full TLS identity verification (certificate + SignedKey), per the WT TLS spec.
pub const VerifyPeerCertificateError = Error || X509.ParseError || X509.Parsed.VerifyError;

fn readConstructedTLV(buf: []const u8, pos: usize, expected_tag: u8) Error!struct { payload: []const u8, next: usize } {
    const element = der_reader.readTlv(buf, pos, expected_tag) catch return error.MalformedExtension;
    return .{ .payload = element.payload, .next = element.next };
}

/// TBSCertificate `extensions` field payload (`SEQUENCE OF Extension`), if present.
fn tbsExtensionsSequencePayload(cert_der: []const u8) (Error || X509.ParseError)![]const u8 {
    const b = cert_der;
    if (b.len < 4) return error.MissingWtIdentityExtension;
    const certificate = try X509.der.Element.parse(b, 0);
    if (certificate.slice.start >= b.len or certificate.slice.end > b.len) return error.MissingWtIdentityExtension;
    const tbs_certificate = try X509.der.Element.parse(b, certificate.slice.start);
    const version_elem = try X509.der.Element.parse(b, tbs_certificate.slice.start);
    const serial_number = if (@as(u8, @bitCast(version_elem.identifier)) == 0xa0)
        try X509.der.Element.parse(b, version_elem.slice.end)
    else
        version_elem;
    const tbs_signature = try X509.der.Element.parse(b, serial_number.slice.end);
    const issuer = try X509.der.Element.parse(b, tbs_signature.slice.end);
    const validity = try X509.der.Element.parse(b, issuer.slice.end);
    const subject = try X509.der.Element.parse(b, validity.slice.end);
    const spki_start: u32 = subject.slice.end;
    const pub_key_info = try X509.der.Element.parse(b, spki_start);

    var pos: u32 = pub_key_info.slice.end;
    while (pos < tbs_certificate.slice.end) {
        if (pos >= b.len) return error.MalformedExtension;
        if (b[pos] == 0xA3) {
            const explicit = try readConstructedTLV(b, pos, 0xA3);
            const inner = try readConstructedTLV(explicit.payload, 0, 0x30);
            return inner.payload;
        }
        const elem = try X509.der.Element.parse(b, pos);
        pos = elem.slice.end;
    }
    return error.MissingWtIdentityExtension;
}

/// Raw `extnValue` OCTET STRING payload for the WT identity extension (still DER-encoded `SignedKey`).
///
/// Walks the TBSCertificate `[3] EXPLICIT Extensions` sequence and matches OID
/// `1.3.6.1.4.1.53594.1.1` only inside a proper `Extension` entry (#120).
pub fn findWtIdentityExtensionExtValue(cert_der: []const u8) Error![]const u8 {
    const exts = tbsExtensionsSequencePayload(cert_der) catch |err| switch (err) {
        error.MissingWtIdentityExtension, error.MalformedExtension => |e| return e,
        else => return error.MissingWtIdentityExtension,
    };

    var pos: usize = 0;
    var found: ?[]const u8 = null;
    while (pos < exts.len) {
        const ext = try readConstructedTLV(exts, pos, 0x30);
        pos = ext.next;
        if (ext.payload.len < extension_oid_tlv.len) continue;
        if (!std.mem.eql(u8, ext.payload[0..extension_oid_tlv.len], &extension_oid_tlv)) continue;

        var p = extension_oid_tlv.len;
        if (p < ext.payload.len and ext.payload[p] == 0x01) {
            if (p + 2 >= ext.payload.len) return error.MalformedExtension;
            p += 3;
        }
        const oct = try readConstructedTLV(ext.payload, p, 0x04);
        if (found != null) return error.MalformedExtension;
        found = oct.payload;
    }
    return found orelse error.MissingWtIdentityExtension;
}

/// Parse `SignedKey` (`SEQUENCE { publicKey OCTET STRING, signature OCTET STRING }`).
pub fn parseSignedKey(signed_key_der: []const u8) Error!struct { public_key_message: []const u8, signature: []const u8 } {
    const seq = try readConstructedTLV(signed_key_der, 0, 0x30);
    if (seq.next != signed_key_der.len) return error.MalformedSignedKey;

    var p: usize = 0;
    const pk = try readConstructedTLV(seq.payload, p, 0x04);
    p = pk.next;
    const sig = try readConstructedTLV(seq.payload, p, 0x04);
    p = sig.next;
    if (p != seq.payload.len) return error.MalformedSignedKey;

    return .{ .public_key_message = pk.payload, .signature = sig.payload };
}

/// SubjectPublicKeyInfo DER of the certificate’s ephemeral key (RFC 5280), as signed in the TLS handshake.
fn subjectPublicKeyInfoTlv(cert_der: []const u8) (Error || X509.ParseError)![]const u8 {
    const b = cert_der;
    const certificate = try X509.der.Element.parse(b, 0);
    const tbs_certificate = try X509.der.Element.parse(b, certificate.slice.start);
    const version_elem = try X509.der.Element.parse(b, tbs_certificate.slice.start);
    const serial_number = if (@as(u8, @bitCast(version_elem.identifier)) == 0xa0)
        try X509.der.Element.parse(b, version_elem.slice.end)
    else
        version_elem;
    const tbs_signature = try X509.der.Element.parse(b, serial_number.slice.end);
    const issuer = try X509.der.Element.parse(b, tbs_signature.slice.end);
    const validity = try X509.der.Element.parse(b, issuer.slice.end);
    const subject = try X509.der.Element.parse(b, validity.slice.end);
    const spki_start: u32 = subject.slice.end;
    const pub_key_info = try X509.der.Element.parse(b, spki_start);
    return b[spki_start..pub_key_info.slice.end];
}

fn sec1FromSubjectPublicKeyInfoPkix(spki: []const u8) Error![]const u8 {
    const seq = try readConstructedTLV(spki, 0, 0x30);
    if (seq.next != spki.len) return error.MalformedSubjectPublicKeyInfo;
    var pos: usize = 0;
    const algo = try readConstructedTLV(seq.payload, pos, 0x30);
    pos = algo.next;
    const bitstr = try readConstructedTLV(seq.payload, pos, 0x03);
    if (bitstr.payload.len < 2) return error.MalformedSubjectPublicKeyInfo;
    if (bitstr.payload[0] != 0) return error.MalformedSubjectPublicKeyInfo;
    return bitstr.payload[1..];
}

fn verifyHostKeySignature(
    key_type: peer_id.KeyType,
    pubkey_data: []const u8,
    signature: []const u8,
    message: []const u8,
) Error!void {
    const Ed25519 = std.crypto.sign.Ed25519;
    const ecdsa = std.crypto.sign.ecdsa;
    switch (key_type) {
        .ED25519 => {
            if (pubkey_data.len != Ed25519.PublicKey.encoded_length) return error.InvalidHostPublicKeyEncoding;
            if (signature.len != Ed25519.Signature.encoded_length) return error.SignedKeySignatureInvalid;
            const pk = Ed25519.PublicKey.fromBytes(pubkey_data[0..Ed25519.PublicKey.encoded_length].*) catch
                return error.InvalidHostPublicKeyEncoding;
            const sig = Ed25519.Signature.fromBytes(signature[0..Ed25519.Signature.encoded_length].*);
            sig.verify(message, pk) catch return error.SignedKeySignatureInvalid;
        },
        .SECP256K1 => {
            if (pubkey_data.len != 33) return error.InvalidHostPublicKeyEncoding;
            const pk = ecdsa.EcdsaSecp256k1Sha256.PublicKey.fromSec1(pubkey_data) catch
                return error.InvalidHostPublicKeyEncoding;
            const sig = ecdsa.EcdsaSecp256k1Sha256.Signature.fromDer(signature) catch
                return error.SignedKeySignatureInvalid;
            sig.verify(message, pk) catch return error.SignedKeySignatureInvalid;
        },
        .ECDSA => {
            const sec1 = sec1FromSubjectPublicKeyInfoPkix(pubkey_data) catch
                return error.InvalidHostPublicKeyEncoding;
            const pk = ecdsa.EcdsaP256Sha256.PublicKey.fromSec1(sec1) catch
                return error.InvalidHostPublicKeyEncoding;
            const sig = ecdsa.EcdsaP256Sha256.Signature.fromDer(signature) catch
                return error.SignedKeySignatureInvalid;
            sig.verify(message, pk) catch return error.SignedKeySignatureInvalid;
        },
        .RSA, .CURVE25519 => return error.UnsupportedHostPublicKeyType,
    }
}

fn peerIdFromPublicKeyEncoding(allocator: std.mem.Allocator, public_key_message: []const u8) Error!peer_id.PeerId {
    const reader = peer_id.PublicKeyReader.init(public_key_message) catch return error.InvalidPublicKeyEncoding;
    const data = reader.getData();
    if (data.len == 0) return error.InvalidPublicKeyEncoding;

    const owned = try allocator.dupe(u8, data);
    defer allocator.free(owned);
    var public_key = peer_id.PublicKey{ .type = reader.getType(), .data = owned };
    return peer_id.PeerId.fromPublicKey(allocator, &public_key) catch return error.InvalidPublicKeyEncoding;
}

/// Verify WT TLS identity: single self-signed cert (time range), WT identity extension, and host signature.
pub fn peerIdFromVerifiedCertificate(
    allocator: std.mem.Allocator,
    cert_der: []const u8,
    now_sec: i64,
) VerifyPeerCertificateError!peer_id.PeerId {
    if (cert_der.len > std.math.maxInt(u32)) return error.CertificateFieldHasInvalidLength;

    const cert_el = try X509.der.Element.parse(cert_der, 0);
    if (@as(usize, @intCast(cert_el.slice.end)) != cert_der.len)
        return error.CertificateTrailingData;

    const x509 = X509{ .buffer = cert_der, .index = 0 };
    const parsed = try x509.parse();

    // RFC 5280 §4.1.2.5.1 validity check. We do NOT use the time comparison
    // baked into `std.crypto.Certificate.verify`: its UTCTime parser maps every
    // two-digit year via `2000 + YY`, so a notBefore of `750101…Z` (rcgen's
    // default 1975-01-01, also the WT spec test vectors) is read as 2075 and
    // every real-world `now` trips `CertificateNotYetValid`. We re-derive the
    // window here with the correct 19xx/20xx pivot.
    try verifyValidityWindow(cert_der, parsed, now_sec);

    // Re-use std's issuer + self-signature verification, but neutralise its
    // (buggy) time comparison by handing it a timestamp inside the window it
    // parsed. WT/rcgen certs use a far-future notAfter (GeneralizedTime
    // 4096), so the parsed notBefore is always a safe in-window value.
    const std_neutral_now: i64 = @intCast(parsed.validity.not_before);
    try parsed.verify(parsed, std_neutral_now);

    const spki = try subjectPublicKeyInfoTlv(cert_der);
    const msg_len = handshake_signature_prefix.len + spki.len;
    if (msg_len > 512) return error.HandshakeMessageTooLong;
    var msg_buf: [512]u8 = undefined;
    @memcpy(msg_buf[0..handshake_signature_prefix.len], handshake_signature_prefix);
    @memcpy(msg_buf[handshake_signature_prefix.len..][0..spki.len], spki);
    const message = msg_buf[0..msg_len];

    const ext = try findWtIdentityExtensionExtValue(cert_der);
    const sk = try parseSignedKey(ext);
    const reader = peer_id.PublicKeyReader.init(sk.public_key_message) catch return error.InvalidPublicKeyEncoding;
    const pk_data = reader.getData();
    if (pk_data.len == 0) return error.InvalidPublicKeyEncoding;
    try verifyHostKeySignature(reader.getType(), pk_data, sk.signature, message);
    return peerIdFromPublicKeyEncoding(allocator, sk.public_key_message);
}

/// RFC 5280 §4.1.2.5 validity-window check that handles UTCTime two-digit years
/// correctly (`YY >= 50` → `19YY`, `YY < 50` → `20YY`).
///
/// `std.crypto.Certificate.parseTime` always computes `2000 + YY`, which is wrong
/// for the very common notBefore of `1975-01-01` emitted by rcgen (reference implementation)
/// and used by the WT TLS spec test vectors — it gets read as 2075 and any
/// present-day `now_sec` fails with `CertificateNotYetValid`. We locate the
/// validity element via the already-parsed issuer slice (validity sits between
/// issuer and subject in a TBSCertificate) and re-parse both bounds here.
fn verifyValidityWindow(
    cert_der: []const u8,
    parsed: X509.Parsed,
    now_sec: i64,
) (X509.ParseError || X509.Parsed.VerifyError)!void {
    const validity = try X509.der.Element.parse(cert_der, parsed.issuer_slice.end);
    const not_before_elem = try X509.der.Element.parse(cert_der, validity.slice.start);
    const not_after_elem = try X509.der.Element.parse(cert_der, not_before_elem.slice.end);

    const not_before = try asn1TimeToUnixSeconds(cert_der, not_before_elem);
    const not_after = try asn1TimeToUnixSeconds(cert_der, not_after_elem);

    if (now_sec < not_before) return error.CertificateNotYetValid;
    if (now_sec > not_after) return error.CertificateExpired;
}

/// Parse an ASN.1 `UTCTime` or `GeneralizedTime` element to seconds since the
/// Unix epoch, applying the RFC 5280 two-digit-year pivot for `UTCTime`.
fn asn1TimeToUnixSeconds(cert_der: []const u8, elem: X509.der.Element) X509.ParseError!i64 {
    const bytes = cert_der[elem.slice.start..elem.slice.end];
    var year: i64 = undefined;
    var i: usize = 0;
    switch (elem.identifier.tag) {
        .utc_time => {
            // "YYMMDDHHMMSSZ"
            if (bytes.len != 13 or bytes[12] != 'Z') return error.CertificateTimeInvalid;
            const yy = try asn1TwoDigits(bytes[0..2]);
            year = if (yy >= 50) 1900 + @as(i64, yy) else 2000 + @as(i64, yy);
            i = 2;
        },
        .generalized_time => {
            // "YYYYMMDDHHMMSSZ" (fractional seconds / offsets unused by WT certs)
            if (bytes.len < 15) return error.CertificateTimeInvalid;
            const hi = try asn1TwoDigits(bytes[0..2]);
            const lo = try asn1TwoDigits(bytes[2..4]);
            year = @as(i64, hi) * 100 + @as(i64, lo);
            i = 4;
        },
        else => return error.CertificateFieldHasWrongDataType,
    }

    const month = try asn1TwoDigits(bytes[i..][0..2]);
    const day = try asn1TwoDigits(bytes[i + 2 ..][0..2]);
    const hour = try asn1TwoDigits(bytes[i + 4 ..][0..2]);
    const minute = try asn1TwoDigits(bytes[i + 6 ..][0..2]);
    const second = try asn1TwoDigits(bytes[i + 8 ..][0..2]);
    if (month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59 or second > 60)
        return error.CertificateTimeInvalid;

    const days = daysFromCivil(year, @intCast(month), @intCast(day));
    return days * 86_400 + @as(i64, hour) * 3_600 + @as(i64, minute) * 60 + @as(i64, second);
}

fn asn1TwoDigits(b: *const [2]u8) X509.ParseError!u8 {
    if (b[0] < '0' or b[0] > '9' or b[1] < '0' or b[1] > '9') return error.CertificateTimeInvalid;
    return (b[0] - '0') * 10 + (b[1] - '0');
}

/// Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's
/// `days_from_civil`). Valid for any year; handles leap years and centuries.
fn daysFromCivil(year: i64, month: i64, day: i64) i64 {
    const y = if (month <= 2) year - 1 else year;
    const era = @divFloor(if (y >= 0) y else y - 399, 400);
    const yoe = y - era * 400; // [0, 399]
    const mp = @mod(month + 9, 12); // Mar=0 … Feb=11
    const doy = @divTrunc(153 * mp + 2, 5) + day - 1; // [0, 365]
    const doe = yoe * 365 + @divTrunc(yoe, 4) - @divTrunc(yoe, 100) + doy; // [0, 146096]
    return era * 146_097 + doe - 719_468;
}

/// Full WT identity verification on a QUIC peer leaf cert, optionally matching `/p2p` from the dial multiaddr.
pub fn verifiedPeerIdFromQuicLeafCertificate(
    allocator: std.mem.Allocator,
    cert_der: []const u8,
    expected_peer: ?peer_id.PeerId,
    now_sec: i64,
) QuicPeerIdentityError!peer_id.PeerId {
    const id = try peerIdFromVerifiedCertificate(allocator, cert_der, now_sec);
    if (expected_peer) |exp| {
        // Compare only the fixed-width identifier value, independent of struct padding.
        var exp_var = exp;
        if (!id.eql(&exp_var)) return error.PeerIdMismatch;
    }
    return id;
}

/// Decode the WT identity extension and derive a PeerId **without** verifying the
/// certificate's self-signature, validity window, or the WT signed-key
/// signature. **Do not use this for authenticated handshakes** — a hostile peer
/// can supply any PeerId in the extension and this function will happily return
/// it. Prefer [`peerIdFromVerifiedCertificate`] / [`verifiedPeerIdFromQuicLeafCertificate`]
/// (#89). Useful for deriving identity metadata when certificate authenticity has already been established out of band.
pub fn peerIdFromCertificateUnverified(allocator: std.mem.Allocator, cert_der: []const u8) Error!peer_id.PeerId {
    const ext = try findWtIdentityExtensionExtValue(cert_der);
    const sk = try parseSignedKey(ext);
    return peerIdFromPublicKeyEncoding(allocator, sk.public_key_message);
}

test "missing extension" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.MissingWtIdentityExtension, peerIdFromCertificateUnverified(a, &[_]u8{ 0x30, 0x00 }));
}

test "verifiedPeerIdFromQuicLeafCertificate rejects expected_peer mismatch" {
    const a = std.testing.allocator;
    const tls_identity_cert = @import("tls_identity_cert.zig");
    const Ed25519 = std.crypto.sign.Ed25519;

    var host_seed: [32]u8 = undefined;
    @memset(&host_seed, 0x11);
    const host_kp = try Ed25519.KeyPair.generateDeterministic(host_seed);
    const TestSigner = struct {
        kp: Ed25519.KeyPair,
        fn sign(ctx: ?*anyopaque, message: []const u8, out_sig: *[64]u8) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            out_sig.* = (try self.kp.sign(message, null)).toBytes();
        }
    };
    var signer = TestSigner{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    @memset(&cert_seed, 0x22);
    const now: i64 = 1_700_000_000;
    var gen = try tls_identity_cert.generate(a, .{
        .host_identity = .{
            .ed25519 = .{
                .public_key_bytes = host_kp.public_key.bytes,
                .sign = TestSigner.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    const wrong = try peer_id.PeerId.random();
    try std.testing.expectError(
        error.PeerIdMismatch,
        verifiedPeerIdFromQuicLeafCertificate(a, gen.cert_der, wrong, now),
    );
}

test "QUIC TLS ALPN uses the WT P2P identifier" {
    try std.testing.expectEqualStrings("wtp2p", quic_application_layer_protocol);
}

// Equal peer IDs compare by their fixed 32-byte value.
test "verifiedPeerIdFromQuicLeafCertificate accepts matching expected_peer (PeerId.eql semantics)" {
    const a = std.testing.allocator;
    const tls_identity_cert = @import("tls_identity_cert.zig");
    const Ed25519 = std.crypto.sign.Ed25519;

    var host_seed: [32]u8 = undefined;
    @memset(&host_seed, 0x33);
    const host_kp = try Ed25519.KeyPair.generateDeterministic(host_seed);
    const TestSigner = struct {
        kp: Ed25519.KeyPair,
        fn sign(ctx: ?*anyopaque, message: []const u8, out_sig: *[64]u8) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            out_sig.* = (try self.kp.sign(message, null)).toBytes();
        }
    };
    var signer = TestSigner{ .kp = host_kp };

    var cert_seed: [32]u8 = undefined;
    @memset(&cert_seed, 0x44);
    const now: i64 = 1_700_000_000;
    var gen = try tls_identity_cert.generate(a, .{
        .host_identity = .{
            .ed25519 = .{
                .public_key_bytes = host_kp.public_key.bytes,
                .sign = TestSigner.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    // Construct the expected PeerId via the WT PublicKey Cap'n Proto path
    // — the same path consumers use to derive their `/p2p/...` dial-target
    // peer id. The cert's SignedKey extension carries the SAME pubkey, but
    // the two PeerId values are derived through separate allocations and must match.
    const PublicKey = @import("../primitives/peer_id.zig").PublicKey;
    var data_buf: [32]u8 = host_kp.public_key.bytes;
    var pk = PublicKey{ .type = .ED25519, .data = &data_buf };
    const expected = try peer_id.PeerId.fromPublicKey(a, &pk);

    const verified = try verifiedPeerIdFromQuicLeafCertificate(a, gen.cert_der, expected, now);
    try std.testing.expect(verified.eql(&expected));
}

// Regression test for the zeam-observed PeerIdMismatch on ECDSA-P-256 hosts:
// the v0.1.6 test above covers the Ed25519 round-trip but ECDSA wraps the
// pubkey in a PKIX SPKI DER inside the WT PublicKey Cap'n Proto's `.data`
// field. This test mirrors zeam's exact init() formula for deriving `me`
// (encodeEcdsaPublicKey → PublicKeyReader → PublicKey{ECDSA, getData}
// → fromPublicKey), mints a cert from the same host pubkey, and verifies
// the same PeerId comes back.
test "verifiedPeerIdFromQuicLeafCertificate accepts matching expected_peer (ECDSA-P-256, zeam-shape)" {
    const a = std.testing.allocator;
    const tls_identity_cert = @import("tls_identity_cert.zig");
    const EcdsaP256 = std.crypto.sign.ecdsa.EcdsaP256Sha256;

    var host_seed: [32]u8 = undefined;
    @memset(&host_seed, 0x55);
    const host_kp = try EcdsaP256.KeyPair.generateDeterministic(host_seed);
    const TestSigner = struct {
        kp: EcdsaP256.KeyPair,
        fn sign(
            ctx: ?*anyopaque,
            message: []const u8,
            out_sig: []u8,
            out_sig_len: *usize,
        ) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const sig = try self.kp.sign(message, null);
            var der_buf: [EcdsaP256.Signature.der_encoded_length_max]u8 = undefined;
            const der = sig.toDer(&der_buf);
            if (der.len > out_sig.len) return error.NoSpaceLeft;
            @memcpy(out_sig[0..der.len], der);
            out_sig_len.* = der.len;
        }
    };
    var signer = TestSigner{ .kp = host_kp };
    const host_pub_sec1: [65]u8 = host_kp.public_key.toUncompressedSec1();

    var cert_seed: [32]u8 = undefined;
    @memset(&cert_seed, 0x66);
    const now: i64 = 1_700_000_000;
    var gen = try tls_identity_cert.generate(a, .{
        .host_identity = .{
            .ecdsa_p256 = .{
                .public_key_sec1_uncompressed = host_pub_sec1,
                .sign = TestSigner.sign,
                .sign_ctx = &signer,
            },
        },
        .not_before_sec = now - 3600,
        .not_after_sec = now + 86_400,
        .cert_key_seed = cert_seed,
    });
    defer gen.deinit(a);

    // Compute expected PeerId via the EXACT chain zeam's init() uses:
    // encodeEcdsaPublicKey → PublicKeyReader.init → getData → PublicKey
    // {ECDSA, that-data} → PeerId.fromPublicKey.
    const host_pub_capnp = try tls_identity_cert.encodeEcdsaPublicKey(a, host_pub_sec1);
    defer a.free(host_pub_capnp);
    const pk_reader = try peer_id.PublicKeyReader.init(host_pub_capnp);
    var host_pk = peer_id.PublicKey{
        .type = .ECDSA,
        .data = pk_reader.getData(),
    };
    const expected = try peer_id.PeerId.fromPublicKey(a, &host_pk);

    const verified = try verifiedPeerIdFromQuicLeafCertificate(a, gen.cert_der, expected, now);
    try std.testing.expect(verified.eql(&expected));
}

test "daysFromCivil matches known epochs" {
    try std.testing.expectEqual(@as(i64, 0), daysFromCivil(1970, 1, 1));
    try std.testing.expectEqual(@as(i64, 10_957), daysFromCivil(2000, 1, 1));
    // 1975-01-01 is 1826 days after the epoch (4 common years + 1 leap year).
    try std.testing.expectEqual(@as(i64, 1826), daysFromCivil(1975, 1, 1));
}
