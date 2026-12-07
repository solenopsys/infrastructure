# Verification goals

This file sets directions for developing models and proofs. These goals do not imply that the properties have already been proven.

## 1. Security

- Verify rutine access restrictions for memory and devices provided by the Owner.
- Investigate whether block encryption provides more effective protection than Linux permissions.
- Prove that a smart contract cannot escape its sandbox under a specified instruction set and minimal hardware constraints such as an MMU and device access control.
- Investigate how to prove that an arbitrary, potentially malicious ComputeSet can run without compromising Revolution.
- Specify and verify participant authority and node admission to clusters.
- Investigate execution isolation and the correctness of transaction and contract validation.
- Prove that cascading Owner authority can support a secure system. This requires visibility levels for BuddyBlocks, such as cluster-only visibility or access limited to a node's Root rutine.

## 2. Consensus

- Specify the participants, state, and transitions of the selected consensus protocols.
- Verify agreement and finalization conditions under explicit failure assumptions.
- Study agreement on cluster membership, transactions, and distributed state separately for each protocol.

## 3. Efficiency

- Describe execution, messaging, memory, and storage costs using an explicit cost model.
- Investigate whether this model provides lower latency, more efficient data processing, and better CPU utilization than Linux for internet services.
- Investigate mathematically whether BuddyBlocks in Expansion can outperform SDNs in latency and network cost, particularly under sudden exponential demand for popular content.
- Study scaling and work distribution across cores, nodes, and clusters.
- Compare model conclusions with implementation measurements; do not treat targets as proven in advance.

## 4. Data processing

- Investigate whether the basic KV, column, table, vector, and graph structures support all required data workloads.
