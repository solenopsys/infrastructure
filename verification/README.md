# Minimal Revolution model

Run from this directory:

```sh
source "$HOME/.elan/env"  # if elan is not already on PATH
lake exe revolution
```

Check proofs with `lake build proofs` (also included in `lake build`). The files are in `src/proofs/security`. The first theorems show that one rutine's access list is not expanded by another rutine's access under the same Owner, and that the HAL check returns `false` when the required capability is absent from the profile. These are properties of the current model functions; they do not prove real MMU isolation, authorization checks, or HAL execution.

`src/proofs/efficiency/BlockReplication.lean` counts requests by block and region and describes ideal cascading replication of one block: each copy creates one new copy per round. The proofs cover independence of counters for different blocks, growth of 1, 2, 4, 8, and an advantage in copy count over a single source creating one copy per round. The counter is not yet connected to placement or replication initiation; network geography, bandwidth, resource contention, failures, latency, and real CDN behavior are not modeled.

`src/proofs/efficiency/BlockDelivery.lean` relates regional block requests, a list of sources, and a condition for replication to a consumer. When copying closer to a region succeeds, the new source becomes available, the old one remains, and sources of other blocks do not change. A separate ideal model of independent transfers proves that parallel loading takes no longer than sequential loading. Both models assume valid inputs and successful copying; they do not model a real network, routing, selection algorithms, bandwidth, request contention, failures, or a CDN, and do not prove superiority over one.

`src/proofs/security/EncryptedBlocks.lean` contains an idealized model in which an observer without a key sees only specified public metadata, while an observer with the key sees the contents. For identical metadata, the same observation is proven for any contents. This follows from the chosen opaque-ciphertext abstraction; it is not a proof of cryptographic security. Ciphertext bytes, keys and their protection, randomness, integrity, metadata leakage, and access to plaintext in memory are not modeled.

Hardware is described in `src/hardware/Hardware.lean`, the Revolution model in `src/software/Revolution.lean`, the cluster in `src/software/Detonation.lean`, and the example in `src/Main.lean`. The example describes a processor with one physical core and two logical CPUs, memory segments, a disk, a network card, and a GPU. Disk capacity, network speed, and video memory are illustrative values. The Owner prepares two rutines, the Reactor performs one queue step, and the Ring delivers a message. The example checks that an application rutine cannot access a segment it was not given.

A node consists of a physical or virtual platform and Revolution OS; the Owner and Reactor are part of the OS state. Detonation groups nodes and stores RutineSet assignments. A cluster is identified by a public key; joining in the model requires a matching key. Being on the same network does not itself add a node to the cluster. String comparison only represents cluster selection: proof of key ownership, node authorization, and the joining protocol are not modeled. Knowing a public key alone is insufficient for security because it is known to other participants.

The local network is described separately in `src/hardware/Network.lean` as a list of nodes. In the example, three nodes are on the network and two belong to the cluster. The network and cluster lists are independent snapshots: the model does not yet synchronize node state between them or check network connectivity.

`src/software/Expansion.lean` describes a platform as a set of clusters and assigns a RutineSet to a selected cluster. The example has two clusters; assignment to a nonexistent cluster is rejected. This only records a decision: resource-based selection, job delivery, coordination with Detonation, execution, global storage, replication, P2P, Gates, and Evolution are not yet modeled. Cluster key uniqueness is not checked.

`src/software/Infrastructure.lean` describes an infrastructure network with four node types: Evolution, Gate, Expansion, and Ground. Each infrastructure node contains a Detonation cluster; Ground represents clusters belonging to network participants. The type denotes a role and does not itself run the corresponding software. The model does not yet check cluster membership or conformance to roles.

`src/software/Behemoth.lean` describes data entities, Table, Column and Tree/KV representations, a BuddyBlocks block metatree, indexes as separate entities, relationships, and shards as RutineSets. The example creates an orders entity and a customer index. Hashes are placeholders; index and relationship targets, record contents, query execution, actual CoW block writes, publication, transactions, and shard placement validation are not modeled. `withRoot` only returns a value with a new tree root.

`src/software/Evolution.lean` describes validators, contracts as RutineSet types, transactions, results, and their dependencies. A Citadel combines Expansion and Evolution state. Keys, signatures, and hashes in the example are placeholders; signature and authority checks, contract execution, determinism, conflict resolution, the DAG and its acyclicity, consensus, and finalization are not modeled. A transaction's presence in a list does not mean it has been validated or accepted.

`src/software/Converged.lean` describes Surfaces and their projections, the execution environment, and the connection method. The example loads Surface Files with a document projection; an unknown Surface is rejected. This records a load decision: module retrieval and execution, rendering, NativeRPC, authorization, and service interaction are not yet modeled.

Client device types are in `src/hardware/Client.lean`. The display method is specified separately: a browser, a mobile app with an embedded WebView (iOS, Android, HarmonyOS, or another platform), or a lightweight Revolution environment. The model describes intended options, not verified compatibility. A projection has types and identifiers for displayed objects and intended actions, including creation; data operations are not yet performed.

`src/hardware/Capabilities.lean` defines an abstract capability profile for Revolution and computes missing capabilities. Interprocessor interrupts are required in a multiprocessor scenario; DMA isolation is required for untrusted DMA devices. The profile describes declared capabilities; it does not verify real hardware or prove security. Specific instructions, the HAL implementation, block devices, and networking require separate verification. ASID/PCID and accelerators are optional; W^X depends on OS policy as well as page permissions.

`src/software/HAL.lean` describes a common interface and adapter configurations for physical machines and guest VMs. It selects an architecture, platform backend, and, for bare metal, a board; a VM configuration describes guest resources and optional paravirtual operations. The HAL belongs to the Owner and Reactor implementation; drivers remain separate rutines. An operation check in the model only reports the presence of a specified capability; it neither performs the operation nor checks authority. The model does not ensure that an arbitrarily constructed OS matches the target platform; the hypervisor, two-stage translation, drivers, and actual HAL implementation are not modeled.

The processor model in `src/hardware/Hardware.lean` distinguishes three target 64-bit architectures: x86-64, ARM64, and RISC-V 64. Choosing an architecture does not itself establish that required capabilities or a working Revolution implementation are available on a particular platform.

The lightweight environment includes descriptions of an HTML/CSS engine, zRun, and zWasm. The model's minimal lists of HTML elements, CSS properties, and web APIs are a design starting point, not a verified sufficient specification or implemented support.

The example assigns a tree to one of two nodes; assignment to a missing node is rejected. Assignment only records a decision: rutine execution, resource availability and sufficiency, identifier uniqueness, network communication, replication, and recovery are not modeled. The model also does not prevent direct creation of a cluster with an arbitrary list of nodes.

`src/software/DetonationState.lean` describes cluster component roles, configuration based on a Behemoth KV entity, a local node snapshot, Bootstrap stages, and application of an external configuration decision. Configuration fields are not serialized into the metatree or automatically linked to placements in `Cluster`. `ConsensusDecision` is an abstract trusted input: VSR, decision validation, agreement, replication, and bootstrapping before Behemoth is available are neither implemented nor proven. Local snapshots need not agree.

The model also describes system objects at different levels: Revolution Owner domains and permissions, local BuddyBlocks copies, Behemoth entity versions, Expansion block placement and resource offers, Evolution rights and payments, and Converged services. These are structural descriptions, not necessarily Behemoth entities or working registries. References, authority, existence of copies, and operation execution are not automatically verified.

The disk, network card, and GPU are separate structures; `Device` combines them into a common list of identified devices. Device operations are not yet described.

`src/software/BuddyBlocks.lean` describes a block with a placeholder identifier and a buddy allocator: allocation of a region of a given order splits free regions in half, and freeing merges free pairs. Order 0 corresponds to 4 KiB; the example allocates 8 KiB from 16 KiB. SHA-256, content storage, I/O, and networking are not modeled. The model does not restrict block size and assumes the input tree is valid.

A block can have a visibility scope: a specific node's Root, a node, a cluster, or the entire network. The policy is stored separately from the block's contents and hash; enforcement, Root identification, authorization, and key management are not yet modeled. Network visibility does not imply permission to decrypt the contents.

This is an educational abstraction, not an OS implementation or a proof of its security. It does not verify the existence and budget of allocated resources, Reactor binding to an existing CPU, MMU or device behavior, or a real ring buffer. Reactor queue order is chosen for the example and provides no scheduling guarantees.

Sources: [Revolution architecture](../whitepaper/struct/technology/revolution/architecture.md), [hardware model](../whitepaper/struct/technology/revolution/mechanism_hardware.md), [Ring](../whitepaper/struct/technology/revolution/mechanism_rings.md).
