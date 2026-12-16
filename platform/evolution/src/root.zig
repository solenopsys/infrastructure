const std = @import("std");
pub const compiler = @import("compiler");
pub const identity = @import("identity.zig");
pub const state = @import("state.zig");
pub const dag_consensus = @import("dag_consensus.zig");
pub const executor = @import("executor.zig");
pub const rutines = @import("rutines.zig");

test {
    _ = rutines;
}

/// Minimal Evolution node integrating crypto-agile auth, DAG BFT consensus,
/// canonical state root, and live Fujin MCB1 smart-contract execution.
pub const EvolutionNode = struct {
    allocator: std.mem.Allocator,
    state_store: state.StateStore,
    consensus: dag_consensus.DagConsensus,
    contracts: executor.ContractRegistry,

    pub fn init(allocator: std.mem.Allocator, validator_count: u16) !EvolutionNode {
        return .{
            .allocator = allocator,
            .state_store = state.StateStore.init(allocator),
            .consensus = try dag_consensus.DagConsensus.init(allocator, validator_count),
            .contracts = executor.ContractRegistry.init(allocator),
        };
    }

    pub fn deinit(self: *EvolutionNode) void {
        self.state_store.deinit();
        self.consensus.deinit();
        self.contracts.deinit();
    }

    /// Pre-consensus validation: verify detached user signature and nonce.
    pub fn validateSignedTx(self: *const EvolutionNode, tx: *const state.SignedTx) bool {
        const acc = self.state_store.getAccount(tx.body.sender) orelse return false;
        if (tx.body.nonce != acc.nonce) return false;
        return identity.verifyProof(&acc.auth, tx.body.digest(), &tx.proof);
    }

    /// Execute all transactions in a finalized DAG vertex and advance account nonces.
    pub fn applyFinalizedVertex(
        self: *EvolutionNode,
        vh: dag_consensus.VertexHash,
    ) !std.ArrayList(executor.ExecutionResult) {
        if (!self.consensus.certificates.contains(vh)) return error.VertexNotFinalized;
        const vertex = self.consensus.vertices.get(vh) orelse return error.UnknownVertex;

        var results: std.ArrayList(executor.ExecutionResult) = .empty;
        errdefer {
            for (results.items) |*r| r.deinit(self.allocator);
            results.deinit(self.allocator);
        }

        for (vertex.txs) |tx| {
            const acc = self.state_store.getAccountPtr(tx.sender) orelse return error.UnknownAccount;
            if (tx.nonce != acc.nonce) return error.InvalidNonce;

            const exec_res = try self.contracts.executeX86_64(
                self.allocator,
                tx.contract,
                @truncate(tx.sender),
                tx.payload,
            );
            acc.nonce += 1;
            try results.append(self.allocator, exec_res);
        }
        return results;
    }
};

test "Evolution: crypto-agile key rotation preserves AccountId" {
    const kp1 = std.crypto.sign.Ed25519.KeyPair.generate(std.testing.io);
    const kp2 = std.crypto.sign.Ed25519.KeyPair.generate(std.testing.io);

    var policy = identity.AuthPolicy{
        .account = 42,
        .primary_alg = .ed25519_v1,
        .primary_key = kp1.public_key.toBytes(),
        .recovery_alg = .slh_dsa_128s_v1,
        .recovery_key = @splat(0x77),
    };

    const msg: state.Hash32 = @splat(0x11);
    const sig1 = try kp1.sign(&msg, null);
    try std.testing.expect(identity.verifyProof(&policy, msg, &.{ .algorithm = .ed25519_v1, .signature = sig1.toBytes() }));

    // Rotate key without changing AccountId (42).
    policy.rotatePrimary(.ed25519_v1, kp2.public_key.toBytes());
    try std.testing.expectEqual(@as(identity.AccountId, 42), policy.account);
    try std.testing.expectEqual(@as(u32, 2), policy.key_epoch);
    try std.testing.expect(!identity.verifyProof(&policy, msg, &.{ .algorithm = .ed25519_v1, .signature = sig1.toBytes() }));

    const sig2 = try kp2.sign(&msg, null);
    try std.testing.expect(identity.verifyProof(&policy, msg, &.{ .algorithm = .ed25519_v1, .signature = sig2.toBytes() }));
}

test "Evolution: optimistic parallel wave partitioning detects write conflicts" {
    const gpa = std.testing.allocator;
    const txs = [_]state.TxBody{
        .{ .sender = 1, .nonce = 0, .contract = 10, .write_accounts = &.{100}, .payload = "" },
        .{ .sender = 2, .nonce = 0, .contract = 10, .write_accounts = &.{200}, .payload = "" }, // independent -> same wave
        .{ .sender = 3, .nonce = 0, .contract = 10, .write_accounts = &.{100}, .payload = "" }, // conflicts on 100 -> wave 2
    };
    var waves = try state.partitionParallelWaves(gpa, &txs);
    defer {
        for (waves.items) |*w| w.deinit(gpa);
        waves.deinit(gpa);
    }
    try std.testing.expectEqual(@as(usize, 2), waves.items.len);
    try std.testing.expectEqual(@as(usize, 2), waves.items[0].items.len);
    try std.testing.expectEqual(@as(usize, 1), waves.items[1].items.len);
}

test "Evolution end-to-end: 4-validator DAG BFT + detached auth + live Fujin 04_quote.fjc MCB1 execution" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;

    var node = try EvolutionNode.init(gpa, 4); // n=4, f=1, quorum=3
    defer node.deinit();

    // 1. Compile real Fujin `04_quote.fjc` contract into Revolution MCB1 and deploy as ContractId 10.
    const mcb = try compiler.compileFileToMcb(
        gpa,
        io,
        "../../tools/fujin/examples/04_quote.fjc",
        .x86_64,
        .O2,
        .{},
        .{ .revolution_dir = "../revolution" },
    );
    try node.contracts.deployMcb(10, mcb);

    // 2. Register user account 77 with Ed25519 key.
    const kp = std.crypto.sign.Ed25519.KeyPair.generate(io);
    try node.state_store.putAccount(.{
        .id = 77,
        .nonce = 0,
        .balance = 10_000,
        .auth = .{
            .account = 77,
            .primary_alg = .ed25519_v1,
            .primary_key = kp.public_key.toBytes(),
        },
    });
    const root_before = try node.state_store.stateRoot();

    // 3. Build & sign Quote transaction (id=1, amount=2501 -> canonical 24 bytes).
    const quote_in = [_]u8{
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xc5, 0x09, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    const body = state.TxBody{
        .sender = 77,
        .nonce = 0,
        .contract = 10,
        .payload = &quote_in,
    };
    const sig = try kp.sign(&body.digest(), null);
    const signed_tx = state.SignedTx{
        .body = body,
        .proof = .{ .algorithm = .ed25519_v1, .signature = sig.toBytes() },
    };

    // Pre-consensus verification of detached user signature.
    try std.testing.expect(node.validateSignedTx(&signed_tx));

    // 4. Validator 0 proposes a round-0 DAG vertex with signature-stripped operational TxBody.
    const tx_slice = [_]state.TxBody{signed_tx.body};
    const vh = try node.consensus.addVertex(.{
        .round = 0,
        .author = 0,
        .parents = &.{},
        .txs = &tx_slice,
        .detached_proofs_digest = @splat(0xab),
    });

    // 5. Collect BFT votes (quorum = 3 of 4).
    try std.testing.expect((try node.consensus.recordVote(vh, 0)) == null);
    try std.testing.expect((try node.consensus.recordVote(vh, 1)) == null);
    const qc = (try node.consensus.recordVote(vh, 2)).?;
    try std.testing.expectEqual(@as(u16, 3), qc.signer_count);

    // 6. Execute finalized vertex against real compiled Fujin MCB1 routine.
    var exec_results = try node.applyFinalizedVertex(vh);
    defer {
        for (exec_results.items) |*r| r.deinit(gpa);
        exec_results.deinit(gpa);
    }
    try std.testing.expectEqual(@as(usize, 1), exec_results.items.len);
    try std.testing.expect(exec_results.items[0].handled);
    try std.testing.expectEqual(@as(usize, 1), exec_results.items[0].emitted.items.len);

    // Verify exact 40-byte canonical Price output (id=1, fee=2, net=2499).
    const expected_price = [_]u8{
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xc3, 0x09, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    try std.testing.expectEqualSlices(u8, &expected_price, exec_results.items[0].emitted.items[0].payload);

    // Nonce advanced and canonical state root changed deterministically.
    try std.testing.expectEqual(@as(u64, 1), node.state_store.getAccount(77).?.nonce);
    const root_after = try node.state_store.stateRoot();
    try std.testing.expect(!std.mem.eql(u8, &root_before, &root_after));
}
