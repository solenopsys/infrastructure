const std = @import("std");

const HmacSha256 = std.crypto.auth.hmac.sha2.HmacSha256;

const mac_len = HmacSha256.mac_length;

fn pSha256(out: []u8, secret: []const u8, seed: []const u8) void {
    var a: [mac_len]u8 = undefined;
    HmacSha256.create(&a, seed, secret);

    var off: usize = 0;
    while (off < out.len) {
        var block: [mac_len]u8 = undefined;
        var ctx = HmacSha256.init(secret);
        ctx.update(&a);
        ctx.update(seed);
        ctx.final(&block);

        const take = @min(mac_len, out.len - off);
        @memcpy(out[off .. off + take], block[0..take]);
        off += take;

        if (off < out.len) {
            var next: [mac_len]u8 = undefined;
            HmacSha256.create(&next, &a, secret);
            a = next;
        }
    }
}

pub fn prf(out: []u8, secret: []const u8, label: []const u8, seed: []const u8) void {
    var label_seed: [256]u8 = undefined;
    @memcpy(label_seed[0..label.len], label);
    @memcpy(label_seed[label.len .. label.len + seed.len], seed);

    pSha256(out, secret, label_seed[0 .. label.len + seed.len]);
}

pub const KeyMaterial = struct {
    client_write_key: [16]u8,
    server_write_key: [16]u8,
    client_write_iv: [4]u8,
    server_write_iv: [4]u8,
};

pub fn keyMaterial(master: [48]u8, client_random: [32]u8, server_random: [32]u8) KeyMaterial {
    var seed: [64]u8 = undefined;
    @memcpy(seed[0..32], &server_random); // server_random FIRST for key expansion
    @memcpy(seed[32..64], &client_random);

    var block: [40]u8 = undefined;
    prf(&block, &master, "key expansion", &seed);

    var km: KeyMaterial = undefined;
    @memcpy(&km.client_write_key, block[0..16]);
    @memcpy(&km.server_write_key, block[16..32]);
    @memcpy(&km.client_write_iv, block[32..36]);
    @memcpy(&km.server_write_iv, block[36..40]);

    return km;
}

pub fn finishedFromHash(master: [48]u8, label: []const u8, transcript_hash: [32]u8) [12]u8 {
    var out: [12]u8 = undefined;
    prf(&out, &master, label, &transcript_hash);

    return out;
}
