## Architecture

At the core of the platform lies a **block** — an immutable byte sequence addressed by its SHA-256 hash. Documents, services, and cluster nodes can all reference the same block without duplicating data.

For example, this page is assembled from multiple blocks. Open the **Page Blocks** panel to inspect the fragment order, SHA-256 hashes, and raw JSON of each block.

## Core Components

- **Revolution OS** manages memory and native execution directly on hardware.
- **Buddy** stores power-of-two blocks and looks them up by SHA-256 hash.
- **Detonation** forms nodes into a cluster and handles replication and HTTP/3 + WebTransport routing.
- **Behemoth** builds snapshots, indexes, and graphs for structured data queries.
- **Converged** powers application interfaces (WASM Effector + Zuno CSS + i18n), while **Evolution** executes smart contracts.

## Getting Started

In the [Quick Start](start.md), build your first Markdown page into content-addressed blocks. Then explore the [Block Format](format.md) to see how fragments are reused across languages and documents.
