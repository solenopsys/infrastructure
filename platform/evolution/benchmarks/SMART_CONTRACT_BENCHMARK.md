# Evolution Smart-Contract Load & Stress Benchmark

Measured on a 16-CPU Linux x86-64 host using real **Contract Z (`.cz`)** smart contracts (`04_quote.cz` and `12_contract_z.cz`) compiled by `lang/fujin` into `-O2` native x86-64 `MCB1` machine code and executed on top of the layered stack:
- **Execution**: `Revolution` `rt.Runtime` IPC + W^X `RX` `MCB1` (`WorkerSession`, lock-free per-core)
- **Consensus**: 4-validator `Expansion` DAG BFT (`expansion.consensus.Engine`, 3/4 quorum certificates)
- **State & Blocks**: `Behemoth` CoW/MVCC KVs (`KV.putBatch` atomic block commits, `FinalizedBlock` chain, `TxReceipt`s, scoped `contract_storage_kv`)
- **Cold Archival**: `Expansion` `ColdArchive` (`EVOB1` detached-proof blocks)

## Reproduction

```sh
cd platform/evolution
../../lang/Z/z build . test
../../lang/Z/z build . bench -Doptimize=ReleaseFast
./zig-out/z/evolution-bench
```

Compilation of both `.cz` contracts (`04_quote.cz`: 5,520 B `MCB1`, `12_contract_z.cz`: 5,760 B `MCB1`) completed in **247.6 ms**.

---

## 1. Pure Native `MCB1` Execution Throughput (Revolution IPC)

100,000 mixed `04_quote.cz` + `12_contract_z.cz` invocations dispatched across Revolution's `ipc.RouterBus` via `WorkerSession`:

![Native MCB1 Scaling](native_mcb1_scaling.svg)

| Threads | Throughput (`calls/sec`) | Total Time (100k calls) | Scaling |
| ---: | ---: | ---: | ---: |
| 1 | 381,867 | 261.87 ms | 1.00× |
| 2 | 787,966 | 126.91 ms | 2.06× |
| 4 | 1,471,115 | 67.98 ms | 3.85× |
| 8 | 2,788,360 | 35.86 ms | 7.30× |
| **16** | **3,372,424** | **29.65 ms** | **8.83×** |

Single-call Revolution IPC + native `MCB1` latency (10,000 samples):
- **P50**: **2.97 µs** (2,966 ns)
- **P95**: **3.18 µs** (3,176 ns)
- **P99**: **4.30 µs** (4,298 ns)

---

## 2. Full End-to-End Blockchain Load Test (20 Blocks × 1,000 Signed Contract Txs)

20,000 signed transactions (`04_quote.cz` + `12_contract_z.cz` + persistent contract storage writes) across **20 finalized blocks**: parallel `AuthProof` verification → 4-validator `Expansion` DAG BFT → O(N) conflict-serializable wave partitioning → multi-core native `MCB1` execution → atomic `Behemoth` `putBatch` commit → 3/4 quorum `Checkpoint` → `FinalizedBlock` chaining → `EVOB1` cold archival.

![End-to-End Blockchain Breakdown](e2e_blockchain_breakdown.svg)

| Threads | E2E TPS | Avg Block Time | Auth (20 blk) | DAG BFT (20 blk) | O(N) Waves | MCB1 Exec | Behemoth Commit | EVOB1 Cold | Determinism |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: |
| 1 | 1,001 | 999.26 ms | 18,753.8 ms | 265.1 ms | 18.3 ms | 135.9 ms | 765.8 ms | 46.3 ms | Bit-identical |
| 4 | 3,225 | 310.08 ms | 4,972.4 ms | 274.6 ms | 16.6 ms | 117.9 ms | 773.9 ms | 46.3 ms | Bit-identical |
| 8 | 4,964 | 201.46 ms | 2,832.7 ms | 272.6 ms | 15.9 ms | 116.4 ms | 745.2 ms | 46.5 ms | Bit-identical |
| **16** | **5,057** | **197.76 ms** | **2,725.9 ms** | **279.0 ms** | **15.6 ms** | **140.9 ms** | **747.7 ms** | **46.0 ms** | **Bit-identical** |

- **Determinism invariant**: `1T == 4T == 8T == 16T` produced bit-for-bit identical `stateRoot` and 20-block cryptographic chain hash (`verifyChain` PASS on all 4 runs).
- **Key architectural bottleneck identified**: `Auth` verification currently accounts for **68.9%** of 16-thread E2E block time because `lang/Z` compiles host executables with Zig's self-hosted `-fno-llvm` backend, leaving `std.crypto.sign.Ed25519` big-integer math unvectorized (`1,098 verify/s` per core vs. ~20,000+ with LLVM/AVX2). Excluding auth, the entire post-auth blockchain pipeline (**4-validator DAG BFT + O(N) waves + native `MCB1` execution + Behemoth batch commit + `EVOB1` cold archival**) already runs at **61.5 ms/block (16,268 TPS)**!

---

## 3. Contention Scaling (4 Blocks × 1,000 Contract Txs @ 4 Threads)

| Contention Profile | Avg Waves / Block | Avg Block Time | E2E TPS |
| --- | ---: | ---: | ---: |
| 0% conflict (1,000 independent accounts) | 1 | 287.11 ms | 3,483 |
| 50% hot-pool (500 independent + 500 across 10 pools) | 51 | 308.59 ms | 3,241 |
| 100% single hot account (fully sequential) | 1,000 | 272.77 ms | 3,666 |

Because O(N) wave partitioning (`0.8 ms/block`) and native `MCB1` execution (`~6 ms/block`) are orders of magnitude faster than signature verification, throughput stays rock-steady (`3.2k–3.7k TPS`) even under extreme single-account contention.

---

## 4. Crypto-Agile Detached `AuthProof` & Cold Archive Savings

![Crypto-Agile Cold Storage Savings](pq_cold_savings.svg)

| Algorithm | 1T Verify Rate | Proof Size | Cold `EVOB1` Record | Cold Storage Saving |
| --- | ---: | ---: | ---: | ---: |
| `ed25519_v1` (Classical) | 1,098 verify/s | 96 B | 32 B digest | **4.0×** |
| `ml_dsa_44_v1` (NIST FIPS 204 PQ) | 1,902 verify/s | 3,732 B | 32 B digest | **117.6×** |
| `hybrid_mldsa44_slh128f_v1` (Post-LLM) | 39 verify/s | 20,852 B | 32 B digest | **652.6×** |

Detaching `AuthProof`s into `Behemoth.Expiring` KV before `EVOB1` cold archival eliminates up to **652.6×** of Post-Quantum / Post-LLM signature bloat from permanent chain history while keeping validator state roots compact.
