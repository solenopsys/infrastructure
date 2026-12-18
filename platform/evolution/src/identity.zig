const std = @import("std");

pub const AccountId = u256;
pub fn accountId(identity_block: []const u8) AccountId {
    return std.mem.readInt(u256, &@import("rutineset").security.hash(identity_block), .big);
}
pub fn encode(id: AccountId) [32]u8 {
    var bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &bytes, id, .big);
    return bytes;
}

/// Versioned cryptographic signature schemes (Crypto-Agility per `evolution/postquantum.md`).
pub const SigAlgorithm = enum(u16) {
    ed25519_v1 = 1,
    ml_dsa_44_v1 = 2, // FIPS 204 (slot for native Revolution routine)
    ml_dsa_87_v1 = 3, // FIPS 204
    slh_dsa_128s_v1 = 4, // FIPS 205 (hash-based)
};

pub const PublicKey = struct {
    algorithm: SigAlgorithm,
    bytes: []const u8,
};

/// Cryptography-independent account identity: `AccountId` never changes when keys or algorithms rotate.
pub const AuthPolicy = struct {
    account: AccountId,
    primary_alg: SigAlgorithm,
    primary_key: [32]u8, // For prototype: 32-byte key or key-commitment hash
    recovery_alg: ?SigAlgorithm = null,
    recovery_key: ?[32]u8 = null,
    key_epoch: u32 = 1,

    pub fn rotatePrimary(self: *AuthPolicy, new_alg: SigAlgorithm, new_key: [32]u8) void {
        self.primary_alg = new_alg;
        self.primary_key = new_key;
        self.key_epoch += 1;
    }
};

/// Detached user authorization proof (separated from operational TxBody so it can be pruned after finality).
pub const AuthProof = struct {
    algorithm: SigAlgorithm,
    signature: [64]u8,
};

pub fn verifyProof(policy: *const AuthPolicy, message_digest: [32]u8, proof: *const AuthProof) bool {
    if (proof.algorithm != policy.primary_alg) return false;
    return switch (proof.algorithm) {
        .ed25519_v1 => blk: {
            const pk = std.crypto.sign.Ed25519.PublicKey.fromBytes(policy.primary_key) catch break :blk false;
            const sig = std.crypto.sign.Ed25519.Signature.fromBytes(proof.signature);
            sig.verify(&message_digest, pk) catch break :blk false;
            break :blk true;
        },
        // Placeholder verification slot for FIPS 204/205 native Revolution routines.
        .ml_dsa_44_v1, .ml_dsa_87_v1, .slh_dsa_128s_v1 => false,
    };
}
