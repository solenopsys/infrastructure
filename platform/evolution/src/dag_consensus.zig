const std = @import("std");
const state = @import("state.zig");

pub const ValidatorId = u16;
pub const Round = u64;
pub const VertexHash = state.Hash32;

/// A DAG block proposed by one validator for a given round.
/// Carries operational `TxBody` items WITHOUT user signatures (per `evolution/postquantum.md §4`).
pub const DagVertex = struct {
    round: Round,
    author: ValidatorId,
    parents: []const VertexHash,
    txs: []const state.TxBody,
    /// Commitment to pruned user auth proofs (not a replacement for validator QC).
    detached_proofs_digest: state.Hash32,

    pub fn hash(self: *const DagVertex) VertexHash {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        var hdr: [10]u8 = undefined;
        std.mem.writeInt(u64, hdr[0..8], self.round, .little);
        std.mem.writeInt(u16, hdr[8..10], self.author, .little);
        hasher.update("Evolution/vertex/v2");
        hasher.update(&hdr);
        hasher.update(&@import("rutineset").security.be(self.parents.len));
        hasher.update(&@import("rutineset").security.be(self.txs.len));
        for (self.parents) |p| hasher.update(&p);
        for (self.txs) |*tx| {
            const d = tx.digest();
            hasher.update(&d);
        }
        hasher.update(&self.detached_proofs_digest);
        var out: VertexHash = undefined;
        hasher.final(&out);
        return out;
    }
};

/// BFT Quorum Certificate attesting that >= 2f+1 validators verified and accepted a vertex.
pub const QuorumCertificate = struct {
    vertex_hash: VertexHash,
    round: Round,
    signer_mask: u64,
    signer_count: u16,
};

/// Minimal DAG + BFT consensus skeleton for a closed validator committee (`n = 3f + 1`).
pub const DagConsensus = struct {
    allocator: std.mem.Allocator,
    validator_count: u16,
    quorum_threshold: u16,
    vertices: std.AutoHashMapUnmanaged(VertexHash, DagVertex) = .empty,
    votes: std.AutoHashMapUnmanaged(VertexHash, u64) = .empty,
    finalized_order: std.ArrayList(VertexHash) = .empty,
    certificates: std.AutoHashMapUnmanaged(VertexHash, QuorumCertificate) = .empty,

    pub fn init(allocator: std.mem.Allocator, validator_count: u16) !DagConsensus {
        if (validator_count < 4 or validator_count > 64) return error.InvalidValidatorSet;
        const f = (validator_count - 1) / 3;
        return .{
            .allocator = allocator,
            .validator_count = validator_count,
            .quorum_threshold = 2 * f + 1,
        };
    }

    pub fn deinit(self: *DagConsensus) void {
        self.vertices.deinit(self.allocator);
        self.votes.deinit(self.allocator);
        self.finalized_order.deinit(self.allocator);
        self.certificates.deinit(self.allocator);
    }

    pub fn addVertex(self: *DagConsensus, vertex: DagVertex) !VertexHash {
        if (vertex.author >= self.validator_count) return error.UnknownValidator;
        // For rounds > 0, require at least quorum_threshold parents from previous rounds.
        if (vertex.round > 0) {
            if (vertex.parents.len < self.quorum_threshold) return error.InsufficientParents;
            for (vertex.parents) |ph| {
                const parent = self.vertices.get(ph) orelse return error.MissingParent;
                if (parent.round >= vertex.round) return error.InvalidParentRound;
            }
        }
        const vh = vertex.hash();
        try self.vertices.put(self.allocator, vh, vertex);
        return vh;
    }

    /// Record a validator vote after independent signature & validity verification.
    /// Returns a `QuorumCertificate` once `>= 2f + 1` distinct validators vote.
    pub fn recordVote(self: *DagConsensus, vh: VertexHash, validator: ValidatorId) !?QuorumCertificate {
        if (validator >= self.validator_count) return error.UnknownValidator;
        const vertex = self.vertices.get(vh) orelse return error.UnknownVertex;
        if (self.certificates.get(vh)) |existing| return existing;

        const bit: u64 = @as(u64, 1) << @intCast(validator);
        const gop = try self.votes.getOrPut(self.allocator, vh);
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* |= bit;

        const count: u16 = @popCount(gop.value_ptr.*);
        if (count >= self.quorum_threshold) {
            const qc = QuorumCertificate{
                .vertex_hash = vh,
                .round = vertex.round,
                .signer_mask = gop.value_ptr.*,
                .signer_count = count,
            };
            try self.certificates.put(self.allocator, vh, qc);
            try self.finalized_order.append(self.allocator, vh);
            return qc;
        }
        return null;
    }
};
