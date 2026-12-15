# Kova registry

A package index and multi-signature attestation service for Kova. GitHub Releases hosts the fixed `.tar.gz` files. The registry verifies each asset, records solver metadata and publishes evidence that clients can check locally.

**KOV-1736 · REG-1 · Step 1** is a design freeze for independent review. This repository has no runnable service or Kova interfaces yet. The target is pure Kova 0.5.0. Annotated interfaces follow review and convergence.

## How a version becomes installable

1. A GitHub Actions job publishes a tagged release using OIDC. Only `kova-pl` packages have bare names. Community names include the GitHub owner.
2. Anyone can submit an Ed25519 signature. Only distinct eligible maintainer keys count. The GitHub prerelease flag selects the threshold. A zero threshold makes the version visible at publish time.
3. Clients resolve visible versions, check the attestation, download directly from GitHub and verify the archive digest. A yank stops fresh resolution. Versioned docs and symbol search follow the same visibility gate.

## Review guide

| Document | What to check |
| --- | --- |
| [Architecture](docs/ARCHITECTURE.md) | Trust, exact signing bytes, verification, state transitions and module ownership |
| [HTTP contract](docs/API_CONTRACT.md) | Routes, payloads, errors, limits and caching |
| [Storage contract](docs/SCHEMA.md) | Transaction rules, durable encoding and recovery |
| [Reference DDL](schema/registry_schema.sql) | Seven logical tables, constraints and indexes |

Phase 1 covers KOV-1736 through KOV-1741. Subpath downloads are deferred. SQL describes the relational contract. The first backend uses an indexed in-memory store with a write-ahead log.

## License

[Apache-2.0 OR MIT](LICENSE) at your option. See [Apache-2.0](LICENSE-APACHE), [MIT](LICENSE-MIT) and the [contribution rules](AGENTS.md).
