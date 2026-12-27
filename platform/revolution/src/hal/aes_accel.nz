const AES = @import("std").crypto.aead.aes_gcm_siv.Aes256GcmSiv;
export fn rev_aes_seal(buf: [*]u8, len: usize, tag: *[16]u8, aad: [*]const u8, n: usize, nonce: *const [12]u8, key: *const [32]u8) void {
    AES.encrypt(buf[0..len], tag, buf[0..len], aad[0..n], nonce.*, key.*);
}
export fn rev_aes_open(buf: [*]u8, len: usize, tag: *const [16]u8, aad: [*]const u8, n: usize, nonce: *const [12]u8, key: *const [32]u8) bool {
    AES.decrypt(buf[0..len], buf[0..len], tag.*, aad[0..n], nonce.*, key.*) catch return false;
    return true;
}
