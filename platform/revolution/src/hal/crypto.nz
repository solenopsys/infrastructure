//! CPU capabilities select an implementation, never the wire algorithm.
//! Specialized objects are compiled separately from the baseline kernel.
const std = @import("std");
const builtin = @import("builtin");
const root = @import("root");
const linked = @hasDecl(root, "crypto_acceleration") and root.crypto_acceleration;
const AES = std.crypto.aead.aes_gcm_siv.Aes256GcmSiv;
const ChaCha = std.crypto.aead.chacha_poly.ChaCha20Poly1305;

pub const Algorithm = enum(u8) {
    aes256_gcm_siv = 1,
    chacha20_poly1305 = 2,
};

pub const Features = struct { aes: bool = false, sha256: bool = false };
// Set once by the boot CPU before secondary CPUs and the scheduler start.
var selected: Features = .{};

pub fn init() void {
    if (linked) selected = root.cryptoFeatures();
}

pub fn capabilities() Features {
    if (linked) return selected;
    return .{
        .aes = std.crypto.core.aes.has_hardware_support,
        .sha256 = builtin.zig_backend != .stage2_c and switch (builtin.cpu.arch) {
            .x86_64 => builtin.cpu.hasAll(.x86, &.{ .sha, .avx2 }),
            .aarch64 => builtin.cpu.has(.aarch64, .sha2),
            else => false,
        },
    };
}

pub fn preferred() Algorithm {
    return if (capabilities().aes) .aes256_gcm_siv else .chacha20_poly1305;
}

extern fn rev_sha256([*]const u8, usize, *[32]u8) void;
extern fn rev_aes_seal([*]u8, usize, *[16]u8, [*]const u8, usize, *const [12]u8, *const [32]u8) void;
extern fn rev_aes_open([*]u8, usize, *const [16]u8, [*]const u8, usize, *const [12]u8, *const [32]u8) bool;

pub fn hash(bytes: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    if (linked and selected.sha256) rev_sha256(bytes.ptr, bytes.len, &out) else std.crypto.hash.sha2.Sha256.hash(bytes, &out, .{});
    return out;
}

// Keep the existing AES key and format. Derive an independent ChaCha key
// even when the same resource mixes algorithms during migration.
fn chaChaKey(key: *const [32]u8) [32]u8 {
    var out: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&out, "revolution/buddy/chacha20-poly1305/v1", key);
    return out;
}

pub fn encrypt(algorithm: Algorithm, bytes: []u8, tag: *[16]u8, aad: []const u8, nonce: [12]u8, key: *const [32]u8) void {
    switch (algorithm) {
        .aes256_gcm_siv => if (linked and selected.aes)
            rev_aes_seal(bytes.ptr, bytes.len, tag, aad.ptr, aad.len, &nonce, key)
        else
            AES.encrypt(bytes, tag, bytes, aad, nonce, key.*),
        .chacha20_poly1305 => {
            var subkey = chaChaKey(key);
            defer std.crypto.secureZero(u8, &subkey);
            ChaCha.encrypt(bytes, tag, bytes, aad, nonce, subkey);
        },
    }
}

pub fn decrypt(algorithm: Algorithm, bytes: []u8, tag: [16]u8, aad: []const u8, nonce: [12]u8, key: *const [32]u8) !void {
    errdefer std.crypto.secureZero(u8, bytes);
    switch (algorithm) {
        .aes256_gcm_siv => if (linked and selected.aes) {
            if (!rev_aes_open(bytes.ptr, bytes.len, &tag, aad.ptr, aad.len, &nonce, key)) return error.AuthenticationFailed;
        } else try AES.decrypt(bytes, bytes, tag, aad, nonce, key.*),
        .chacha20_poly1305 => {
            var subkey = chaChaKey(key);
            defer std.crypto.secureZero(u8, &subkey);
            try ChaCha.decrypt(bytes, bytes, tag, aad, nonce, subkey);
        },
    }
}
