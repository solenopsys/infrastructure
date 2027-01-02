# Membrane

Membrane implements the business logic of the **Gates ring** shielding the Citadel (`Expansion` + `Evolution`) as Revolution `RutineSet` services deployed on Detonation clusters (typically 1-node clusters).

## Architecture

- **Ordinary Detonation clusters & clients** never participate in a DHT; they only connect to any single live Membrane Gate.
- **Inside Membrane (`src/ring.nz`)**, Gates form an internal XOR-DHT ring to:
  1. Maintain live peer Gate membership and evict stale Gates without a single point of failure.
  2. Deterministically route hot **BuddyBlocks** edge-cache lookups across regional Gates (`behemoth.MemoryCache`), terminating repeated requests inside Membrane with zero Citadel load.
  3. Balance and fail over control-plane requests toward healthy Citadel instances.
- **Boundary admission (`src/admission.nz`)** enforces constant-time token checks, per-client rate limiting, and `VisibilityPolicy` before traffic reaches the Citadel.
- **RutineSets (`src/rutines.nz`)** expose `membrane_ingress`, `membrane_cache`, and `membrane_citadel_bridge` on Detonation clusters, reusing `behemoth.MemoryCache` and bridging approved control-plane commands to `expansion.rutines`.

## Block visibility

`MembraneGate.resolveBlock` reads the current policy from the local directory
before looking up cached bytes or donor addresses. A missing record returns
`BlockNotFound`. Regional reads use the receiving Gate's region. For private
blocks, register a token with `gate.admission.addAccountToken(token, account)`
and supply the same account and token on the request. A generic `addToken`
credential cannot prove ownership.

## Build & Test

```bash
../../lang/Z/z build . test
```
