const std = @import("std");
pub const compiler = @import("compiler");
pub const network = @import("rutineset").security;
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
    chain_id: u64 = 1,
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
        return self.validateAt(tx, acc, acc.nonce);
    }

    fn validateAt(self: *const EvolutionNode, tx: *const state.SignedTx, acc: state.AccountState, nonce: u64) bool {
        if (tx.body.chain_id != self.chain_id or tx.body.key_epoch != acc.auth.key_epoch or
            tx.body.contract != acc.allowed_contract or tx.body.nonce != nonce or nonce == std.math.maxInt(u64)) return false;
        return identity.verifyProof(&acc.auth, tx.body.digest(), &tx.proof);
    }

    /// Execute all transactions in a finalized DAG vertex and advance account nonces.
    pub fn applyFinalizedVertex(
        self: *EvolutionNode,
        vh: dag_consensus.VertexHash,
        proofs: []const identity.AuthProof,
    ) !std.ArrayList(executor.ExecutionResult) {
        if (!self.consensus.certificates.contains(vh)) return error.VertexNotFinalized;
        const vertex = self.consensus.vertices.get(vh) orelse return error.UnknownVertex;

        // Validate the entire batch before execution, while detached proofs are available.
        if (!std.mem.eql(u8, &vh, &vertex.hash()) or vertex.txs.len != proofs.len or !std.mem.eql(u8, &vertex.detached_proofs_digest, &proofDigest(proofs))) return error.InvalidProof;
        var next: std.AutoHashMapUnmanaged(identity.AccountId, u64) = .empty;
        defer next.deinit(self.allocator);
        for (vertex.txs, proofs) |body, proof| {
            const acc = self.state_store.getAccount(body.sender) orelse return error.UnknownAccount;
            const nonce = next.get(body.sender) orelse acc.nonce;
            if (!self.validateAt(&.{ .body = body, .proof = proof }, acc, nonce)) return error.InvalidProof;
            try next.put(self.allocator, body.sender, nonce + 1);
        }
        var results: std.ArrayList(executor.ExecutionResult) = .empty;
        errdefer {
            for (results.items) |*r| r.deinit(self.allocator);
            results.deinit(self.allocator);
        }

        try results.ensureTotalCapacity(self.allocator, vertex.txs.len);
        for (vertex.txs) |tx| {
            const acc = self.state_store.getAccountPtr(tx.sender) orelse return error.UnknownAccount;

            const exec_res = try self.contracts.executeX86_64(
                self.allocator,
                tx.contract,
                acc.endpoint,
                tx.payload,
            );
            results.appendAssumeCapacity(exec_res);
        }
        var updates = next.iterator();
        while (updates.next()) |entry| self.state_store.getAccountPtr(entry.key_ptr.*).?.nonce = entry.value_ptr.*;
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
        .endpoint = 77,
        .allowed_contract = 10,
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
        0xc5, 0x09, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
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
        .detached_proofs_digest = proofDigest(&.{signed_tx.proof}),
    });

    // 5. Collect BFT votes (quorum = 3 of 4).
    try std.testing.expect((try node.consensus.recordVote(vh, 0)) == null);
    try std.testing.expect((try node.consensus.recordVote(vh, 1)) == null);
    const qc = (try node.consensus.recordVote(vh, 2)).?;
    try std.testing.expectEqual(@as(u16, 3), qc.signer_count);

    // 6. Execute finalized vertex against real compiled Fujin MCB1 routine.
    try std.testing.expectError(error.InvalidProof, node.applyFinalizedVertex(vh, &.{}));
    var exec_results = try node.applyFinalizedVertex(vh, &.{signed_tx.proof});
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
        0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0xc3, 0x09, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    try std.testing.expectEqualSlices(u8, &expected_price, exec_results.items[0].emitted.items[0].payload);

    // Nonce advanced and canonical state root changed deterministically.
    try std.testing.expectEqual(@as(u64, 1), node.state_store.getAccount(77).?.nonce);
    const root_after = try node.state_store.stateRoot();
    try std.testing.expect(!std.mem.eql(u8, &root_before, &root_after));
}

pub fn proofDigest(proofs: []const identity.AuthProof) state.Hash32 {
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    h.update("Evolution/proofs/v1");
    for (proofs) |proof| {
        h.update(&network.be(@backingInt(proof.algorithm)));
        h.update(&proof.signature);
    }
    var digest: state.Hash32 = undefined;
    h.final(&digest);
    return digest;
}

/// Owner-side AUTHORIZE. The caller supplies the current identity and
/// grant from the owner's authority, never from the remote request.
pub fn sharePrivateKey(session: *network.Session, current: ?network.Principal, epoch: u64, access: network.Access, active: ?network.Key, now: u64, protection: network.Protection) ![48]u8 {
    try session.check(current, epoch);
    if (protection.mode != .private or !access.authorize(session.local, session.peer.id, protection.resource, read_key, now, active)) return error.AccessDenied;
    var frame: [48]u8 = undefined;
    try session.send(current, epoch, &(access.id() ++ network.be(protection.epoch)), &frame, &protection.key);
    return frame;
}

pub const read_key: u64 = 2;
pub fn receivePrivateKey(session: *network.Session, owner: network.Principal, epoch: u64, access: network.Access, key_epoch: u64, frame: *const [48]u8) !network.Protection {
    if (access.operation != read_key or !std.mem.eql(u8, &access.subject, &session.local.id) or !std.mem.eql(u8, &access.issuer, &owner.id)) return error.AccessDenied;
    var result = network.Protection{ .mode = .private, .resource = access.resource, .epoch = key_epoch, .key = undefined };
    try session.receive(owner, epoch, &(access.id() ++ network.be(key_epoch)), &result.key, frame);
    return result;
}

test "owner releases resource key only under active Access" {
    const t = std.testing;
    const a = network.PrivateKey.generate(t.io);
    const b = network.PrivateKey.generate(t.io);
    const owner = network.Principal{ .id = network.hash("alice"), .key = a.public_key.toBytes() };
    const user = network.Principal{ .id = network.hash("bob"), .key = b.public_key.toBytes() };
    var left = network.Handshake.init(.source, owner, @splat(21));
    var right = network.Handshake.init(.target, user, @splat(22));
    const pa = try left.identify(right.local, 1, a);
    const pb = try right.identify(left.local, 1, b);
    var sender = try left.finish(right.local, user, 1, pb);
    defer sender.close();
    var recipient = try right.finish(left.local, owner, 1, pa);
    defer recipient.close();
    const p = network.Protection{ .mode = .private, .resource = network.hash("file"), .key = network.hash("key"), .epoch = 9 };
    var grant = network.Access{ .issuer = owner.id, .subject = user.id, .resource = p.resource, .operation = read_key, .expires = 10 };
    try grant.sign(a);
    try t.expectError(error.AccessDenied, sharePrivateKey(&sender, user, 1, grant, null, 1, p));
    const frame = try sharePrivateKey(&sender, user, 1, grant, grant.id(), 1, p);
    try t.expectEqual(p, try receivePrivateKey(&recipient, owner, 1, grant, 9, &frame));
}

test "transaction signature commits chain, permissions, epoch and write accounts" {
    const t = std.testing;
    var node = try EvolutionNode.init(t.allocator, 4);
    defer node.deinit();
    const key = network.PrivateKey.generate(t.io);
    const id = identity.accountId("identity");
    try node.state_store.putAccount(.{ .id = id, .endpoint = 1, .allowed_contract = 7, .auth = .{ .account = id, .primary_alg = .ed25519_v1, .primary_key = key.public_key.toBytes() } });
    var body = state.TxBody{ .sender = id, .nonce = 0, .contract = 7, .payload = "test" };
    const proof = identity.AuthProof{ .algorithm = .ed25519_v1, .signature = (try key.sign(&body.digest(), null)).toBytes() };
    try t.expect(node.validateSignedTx(&.{ .body = body, .proof = proof }));
    node.chain_id = 2;
    try t.expect(!node.validateSignedTx(&.{ .body = body, .proof = proof }));
    node.chain_id = 1;
    body.write_accounts = &.{9};
    try t.expect(!node.validateSignedTx(&.{ .body = body, .proof = proof }));
    body.write_accounts = &.{};
    node.state_store.getAccountPtr(id).?.auth.rotatePrimary(.ed25519_v1, key.public_key.toBytes());
    try t.expect(!node.validateSignedTx(&.{ .body = body, .proof = proof }));
}
