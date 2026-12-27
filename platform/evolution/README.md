# Evolution (Prototype)

Minimal Native Z prototype of the **Evolution** bare-metal blockchain layer integrating crypto-agile authorization, a DAG BFT consensus skeleton, canonical state root calculation, and live **Fujin MCB1** routine execution via **Revolution ABI**.

## Implemented Scope

- [`src/identity.nz`](src/identity.nz): Cryptography-independent `AccountId`, versioned `SigAlgorithm` (`ed25519_v1`, `ml_dsa_44_v1`, `ml_dsa_87_v1`, `slh_dsa_128s_v1`), key rotation without changing account identity, and detached `AuthProof` verification.
- [`src/state.nz`](src/state.nz): Signature-stripped `TxBody`, `StateStore` with deterministic sorted SHA-256 `stateRoot()`, and optimistic parallel conflict wave partitioning.
- [`src/dag_consensus.nz`](src/dag_consensus.nz): Closed-committee (`n = 3f + 1`) DAG vertex validation, `2f + 1` `QuorumCertificate` finalization, and separation of user auth proofs from finalized blocks.
- [`src/executor.nz`](src/executor.nz): Live `MCB1` contract deployment and execution via `revolution-abi` (`abi.rutine.Call` / `abi.rutine.Operations`).
- [`src/root.nz`](src/root.nz): End-to-end `EvolutionNode` test compiling `04_quote.fjc` → `MCB1`, verifying Ed25519 user auth, finalizing via 3/4 quorum, executing the native routine, and asserting the 40-byte canonical output and state root.

## Running Tests

```bash
../../tools/Z/z build . test
```
