//! Key derivation function
//!
//! Given a master key and salt, generate the following keys:
//! * RTP encryption key
//! * RTP Auth key
//! * RTP Salt
//! * RTCP encryption key
//! * RTCP Auth key
//! * RTCP Salt

const std = @import("std");

const aes = std.crypto.core.aes;
const ctr = std.crypto.core.modes.ctr;

pub const Labels = struct {
    pub const RTP_ENC_KEY_LABEL: u8 = 0;
    pub const RTP_AUTH_LABEL: u8 = 1;
    pub const RTP_SALT_LABEL: u8 = 2;

    pub const RTCP_ENC_KEY_LABEL: u8 = 3;
    pub const RTCP_AUTH_LABEL: u8 = 4;
    pub const RTCP_SALT_LABEL: u8 = 5;
};

const IV_LENGTH = 16;

pub fn Kdf(comptime Aes: type) type {
    return struct {
        pub const block_length = Aes.block.block_length;
        ctx: std.crypto.core.aes.AesEncryptCtx(Aes),

        pub fn init(master_key: [block_length]u8) @This() {
            return .{ .ctx = Aes.initEnc(master_key) };
        }

        pub fn derive(kdf: *const @This(), label: u8, master_salt: []const u8, comptime out_size: usize, out: *[out_size]u8) void {
            var iv: [IV_LENGTH]u8 = @splat(0);
            @memcpy(iv[0..master_salt.len], master_salt);
            iv[7] ^= label;

            const input: [out_size]u8 = @splat(0);
            ctr(@TypeOf(kdf.ctx), kdf.ctx, out, &input, iv, .big);
        }
    };
}
