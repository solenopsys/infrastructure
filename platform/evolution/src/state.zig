const std = @import("std");
const identity = @import("identity.zig");

pub const ContractId = u16;
pub const Hash32 = [32]u8;

/// Operational transaction body (stored in finalized DAG blocks WITHOUT user signatures).
pub const TxBody = struct {
    sender: identity.AccountId,
    nonce: u64,
    contract: ContractId,
    /// Explicit write-set hint for optimistic parallel conflict detection.
    write_accounts: []const identity.AccountId = &.{},
    payload: []const u8,

    pub fn digest(self: *const TxBody) Hash32 {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        var buf: [18]u8 = undefined;
        std.mem.writeInt(u64, buf[0..8], self.sender, .little);
        std.mem.writeInt(u64, buf[8..16], self.nonce, .little);
        std.mem.writeInt(u16, buf[16..18], self.contract, .little);
        hasher.update(&buf);
        hasher.update(self.payload);
        var out: Hash32 = undefined;
        hasher.final(&out);
        return out;
    }
};

/// Signed transaction submitted by a client; `proof` is verified before consensus and pruned after finality.
pub const SignedTx = struct {
    body: TxBody,
    proof: identity.AuthProof,
};

pub const AccountState = struct {
    id: identity.AccountId,
    nonce: u64 = 0,
    balance: u128 = 0,
    auth: identity.AuthPolicy,
};

pub const TxOutcome = struct {
    tx_digest: Hash32,
    accepted: bool,
    emitted_count: usize,
    first_emit_payload: ?[]u8 = null,
};

/// Canonical state store with deterministic SHA-256 state root (sorted by AccountId).
pub const StateStore = struct {
    allocator: std.mem.Allocator,
    accounts: std.AutoHashMapUnmanaged(identity.AccountId, AccountState) = .empty,

    pub fn init(allocator: std.mem.Allocator) StateStore {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StateStore) void {
        self.accounts.deinit(self.allocator);
    }

    pub fn putAccount(self: *StateStore, acc: AccountState) !void {
        try self.accounts.put(self.allocator, acc.id, acc);
    }

    pub fn getAccount(self: *const StateStore, id: identity.AccountId) ?AccountState {
        return self.accounts.get(id);
    }

    pub fn getAccountPtr(self: *StateStore, id: identity.AccountId) ?*AccountState {
        return self.accounts.getPtr(id);
    }

    /// Compute canonical SHA-256 state root over accounts sorted by `AccountId`.
    pub fn stateRoot(self: *const StateStore) !Hash32 {
        var ids: std.ArrayList(identity.AccountId) = .empty;
        defer ids.deinit(self.allocator);

        var it = self.accounts.keyIterator();
        while (it.next()) |k| try ids.append(self.allocator, k.*);
        std.mem.sort(identity.AccountId, ids.items, {}, std.sort.asc(identity.AccountId));

        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        for (ids.items) |id| {
            const acc = self.accounts.get(id).?;
            var buf: [36]u8 = undefined;
            std.mem.writeInt(u64, buf[0..8], acc.id, .little);
            std.mem.writeInt(u64, buf[8..16], acc.nonce, .little);
            std.mem.writeInt(u128, buf[16..32], acc.balance, .little);
            std.mem.writeInt(u32, buf[32..36], acc.auth.key_epoch, .little);
            hasher.update(&buf);
        }
        var root: Hash32 = undefined;
        hasher.final(&root);
        return root;
    }
};

/// Partition a batch of transactions into conflict-free parallel execution waves.
/// Two transactions conflict if they share a `sender` or overlap in `write_accounts`.
pub fn partitionParallelWaves(
    allocator: std.mem.Allocator,
    txs: []const TxBody,
) !std.ArrayList(std.ArrayList(usize)) {
    var waves: std.ArrayList(std.ArrayList(usize)) = .empty;
    errdefer {
        for (waves.items) |*w| w.deinit(allocator);
        waves.deinit(allocator);
    }

    for (txs, 0..) |tx, tx_idx| {
        var placed = false;
        for (waves.items) |*wave| {
            var conflict = false;
            for (wave.items) |other_idx| {
                if (txsConflict(&tx, &txs[other_idx])) {
                    conflict = true;
                    break;
                }
            }
            if (!conflict) {
                try wave.append(allocator, tx_idx);
                placed = true;
                break;
            }
        }
        if (!placed) {
            var new_wave: std.ArrayList(usize) = .empty;
            errdefer new_wave.deinit(allocator);
            try new_wave.append(allocator, tx_idx);
            try waves.append(allocator, new_wave);
        }
    }
    return waves;
}

fn txsConflict(a: *const TxBody, b: *const TxBody) bool {
    if (a.sender == b.sender) return true;
    for (a.write_accounts) |wa| {
        if (wa == b.sender) return true;
        for (b.write_accounts) |wb| {
            if (wa == wb) return true;
        }
    }
    for (b.write_accounts) |wb| {
        if (wb == a.sender) return true;
    }
    return false;
}
