# Evolution Smart-Contract Load & Stress Benchmark

Measured on an **AMD Ryzen 7 8845H (16 CPUs: `SHA-NI`, `AES-NI`, `AVX2`, `BMI2`, `ADX`)** using real **Contract Z (`.cz`)** smart contracts (`04_quote.cz` and `12_contract_z.cz`) compiled by `lang/fujin` into `-O2` native x86-64 `MCB1` machine code and executed on top of the layered stack:
- **Hardware Crypto HAL**: `Revolution` `hal/crypto.nz` + `hal/sha_accel.nz` (`SHA-NI`) + `hal/ed25519_accel.nz` (`BMI2/ADX` `mulxq`/`adcx`/`adox` + 4-bit Pippenger batch-64 Ed25519), zero external C libraries
- **Execution**: `Revolution` `rt.Runtime` IPC + W^X `RX` `MCB1` (`WorkerSession`, lock-free per-core)
- **Consensus**: 4-validator `Expansion` DAG BFT (`expansion.consensus.Engine`, 3/4 quorum certificates)
- **State & Blocks**: `Behemoth` CoW/MVCC KVs (`KV.putBatch` atomic block commits, `FinalizedBlock` chain, `TxReceipt`s, scoped `contract_storage_kv`)
- **Cold Archival**: `Expansion` `ColdArchive` (`EVOB1` detached-proof blocks)

## Reproduction

```sh
cd platform/revolution && ../../lang/Z/z build . test
cd ../evolution
../../lang/Z/z build . test
../../lang/Z/z build . bench -Doptimize=ReleaseFast
./zig-out/z/evolution-bench
```

Compilation of both `.cz` contracts (`04_quote.cz`: 5,520 B `MCB1`, `12_contract_z.cz`: 5,760 B `MCB1`) completed in **247–292 ms**.

---

## 1. Pure Native `MCB1` Execution Throughput (Revolution IPC)

100,000 mixed `04_quote.cz` + `12_contract_z.cz` invocations dispatched across Revolution's `ipc.RouterBus` via `WorkerSession`:

![Native MCB1 Scaling](native_mcb1_scaling.svg)

| Threads | Peak Throughput (`calls/sec`) | Scaling |
| ---: | ---: | ---: |
| 1 | 381,867 | 1.00× |
| 2 | 787,966 | 2.06× |
| 4 | 1,471,115 | 3.85× |
| 8 | 2,788,360 | 7.30× |
| **16** | **3,372,424** | **8.83×** |

Single-call Revolution IPC + native `MCB1` latency (10,000 samples): **P50 = 2.97 µs**, **P95 = 3.18–3.73 µs**, **P99 = 3.92–4.30 µs**.

---

## 2. Full End-to-End Blockchain Load Test (20 Blocks × 1,000 Signed Contract Txs)

20,000 signed transactions (`04_quote.cz` + `12_contract_z.cz` + persistent contract storage writes) across **20 finalized blocks**: parallel hardware-accelerated `AuthProof` verification → 4-validator `Expansion` DAG BFT → O(N) conflict-serializable wave partitioning → multi-core native `MCB1` execution → atomic `Behemoth` `putBatch` commit → 3/4 quorum `Checkpoint` → `FinalizedBlock` chaining → `EVOB1` cold archival.

![End-to-End Blockchain Breakdown](e2e_blockchain_breakdown.svg)

| Configuration | E2E TPS | Avg Block Time | Auth (20 blk) | DAG BFT | O(N) Waves | MCB1 Exec | Behemoth Commit | EVOB1 Cold | Determinism |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: |
| 1T Software Baseline | 1,001 | 999.26 ms | 18,753.8 ms | 265.1 ms | 18.3 ms | 135.9 ms | 765.8 ms | 46.3 ms | Bit-identical |
| **1T HW HAL (`SHA-NI` + `BMI2/ADX`)** | **7,424** | **134.70 ms** | **1,446.2 ms** | 266.0 ms | 17.1 ms | 140.1 ms | 780.2 ms | 44.4 ms | Bit-identical |
| **4T HW HAL** | **11,432** | **87.48 ms** | **510.8 ms** | 266.7 ms | 16.7 ms | 124.0 ms | 787.0 ms | 44.3 ms | Bit-identical |
| **8T HW HAL** | **13,009** | **76.87 ms** | **362.7 ms** | 269.7 ms | 15.2 ms | 118.5 ms | 727.9 ms | 43.4 ms | **Bit-identical** |
| **16T HW HAL** | **12,347** | **80.99 ms** | **329.1 ms** | 266.3 ms | 16.3 ms | 177.1 ms | 787.3 ms | 43.7 ms | Bit-identical |

- **Hardware HAL Impact**: Activating `Revolution HAL` `SHA-NI` + `BMI2/ADX` Ed25519 Batch-64 cut 1T auth verification time by **12.97×** (`18.75 s → 1.45 s`) and boosted full E2E blockchain throughput from **1,001 → 7,424 TPS (7.42×)** on 1 core and **4,964 → 13,009 TPS (`76.9 ms/block`)** on 8 cores!
- **Determinism invariant**: `1T == 4T == 8T == 16T` produced bit-for-bit identical `stateRoot` and 20-block cryptographic chain hash (`verifyChain` PASS on all runs).

---

## 3. Contention Scaling (4 Blocks × 1,000 Contract Txs @ 4 Threads, HW HAL)

| Contention Profile | Avg Waves / Block | Avg Block Time | E2E TPS |
| --- | ---: | ---: | ---: |
| 0% conflict (1,000 independent accounts) | 1 | 68.39 ms | **14,622** |
| 50% hot-pool (500 independent + 500 across 10 pools) | 51 | 105.24 ms | **9,502** |
| 100% single hot account (fully sequential) | 1,000 | 69.53 ms | **14,382** |

---

## 4. Crypto-Agile Hardware Auth & Cold Archive Savings

![Crypto-Agile Cold Storage Savings](pq_cold_savings.svg)

| Algorithm | 1T Verify Rate | Speedup vs SW | Proof Size | Cold `EVOB1` Record | Cold Storage Saving |
| --- | ---: | ---: | ---: | ---: | ---: |
| `ed25519_v1` (SW baseline) | 1,098 verify/s | 1.00× | 96 B | 32 B digest | 4.0× |
| **`ed25519_v1` HW Single (`BMI2/ADX`)** | **7,550 verify/s** | **6.88×** | 96 B | 32 B digest | **4.0×** |
| **`ed25519_v1` HW Batch-64 (Pippenger)** | **16,490 verify/s** | **15.02×** | 96 B | 32 B digest | **4.0×** |
| `ml_dsa_44_v1` (NIST FIPS 204 PQ) | 1,831 verify/s | — | 3,732 B | 32 B digest | **117.6×** |
| `hybrid_mldsa44_slh128f_v1` (Post-LLM) | 40 verify/s | — | 20,852 B | 32 B digest | **652.6×** |
