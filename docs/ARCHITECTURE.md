# Registry architecture · REG-1

KOV-1736 through KOV-1741, Step 1 review baseline. This document owns identity, evidence, trust and transitions. The [HTTP contract](API_CONTRACT.md) owns external shapes and limits. The [storage contract](SCHEMA.md) owns atomicity and durable bytes. All three are normative for Step 2.

## System and trust boundaries

```text
GitHub Actions ── bearer + metadata ──┐
independent signers ── public POST ──┼─> HTTPS router ─> application commands
clients ── GET ──> CDN ──────────────┘         │                  │
                                     query projections    evidence adapters
                                               │          ├─ pinned OIDC JWKS
operator ── offline local commands ──> single writer      └─ GitHub REST + asset
                                               │                  │
                                      Storage transaction <─ verified facts
                                        │              │
                                  indexed state    WAL + snapshot
clients ───────── direct download + local verification ─────> GitHub Releases
```

One deployment serves one registry audience. The TLS edge, registry process, operator, durable volume, clock, GitHub issuer and GitHub API are trusted for their respective facts. Use authenticated transport to origin, strip spoofable forwarding headers, disable request/response body logging and never put tokens, redirect URLs or archive bytes in traces, error messages, caches or files. Keep the upstream credential, if any, read-only and scoped to GitHub API requests. The service has no maintainer private keys.

- Treat repositories, workflows, publication data, CDN input, signatures, docs and AI content as untrusted. OIDC establishes a repository job identity. It does not establish code safety or independent approval. A compromised job can submit bad metadata and assets. Zero thresholds explicitly accept this risk.
- Namespace squatting, owner recycling, branch publication and moved tags are checked at admission. A GitHub observation cannot lock upstream state. Deletion or replacement after publication can break availability. Hash mismatch always stops installation. No proxy, archive fallback, source snapshot or subpath download in Phase 1.
- A signer attests exactly the eleven fields below. Solver metadata, policy, artifact digests and the registry's receipt times are registry assertions. Clients requiring an independent trust root must pin approved keys and minimum thresholds out of band. A compromised registry could substitute a zero policy. Neither the WAL checksum nor an ETag is a trust root.
- Bound request size before parsing, enforce upstream deadlines, rate limit public writes and limit simultaneous downloads. Never execute archive contents, examples, Markdown or index instructions. Bound and escape all diagnostics. No shell, foreign crypto library, database driver or application C FFI.

## Identity and bytes to sign

Resolve bare names only to `kova-pl`. Namespace is the lowercase ASCII GitHub owner. Validate before folding owner case, never fold owner punctuation. Require a positive immutable GitHub owner ID pinned by the operator at namespace enrollment, including `kova-pl`. Package names arrive lowercase. Replace every `_` with `-` for the stored, displayed and signed name. Keys are `(namespace, normalized_name)`. Preserve the first input spelling privately and reject subsequent publish attempts with another spelling, even for another version. Both spellings resolve on lookup. Bind the package permanently to numeric repository ID, owner ID and GitHub full name. Reject rename, transfer and ID reuse at a familiar path. No implicit migration or version replacement, including after yank.

The [API scalar rules](API_CONTRACT.md#wire-types) define the only accepted strings. Use the GitHub REST full name with exact case for `repo` and the URL. Use the GitHub release's boolean as the only channel selector, independent of version spelling. `true` means `prerelease` and `false` means `release`.

**Payload v1** starts with the 25 ASCII bytes `kova-registry-release-v1\n` (last byte `0a`, no CR, BOM or NUL). Append exactly eleven frames in table order. Each is an unsigned four-byte big-endian byte length followed by that many ASCII bytes. There is no field count, padding, separator or final newline. No JSON, trimming, locale conversions or second URL decoding. Reject invalid input before encoding and any surplus or incomplete bytes when decoding.

| # | Value | Encoding |
|---|---|---|
| 1 | namespace | canonical lowercase owner |
| 2 | name | normalized package |
| 3 | version | exact accepted version |
| 4 | prerelease | literal `true` or `false` |
| 5 | repository_id | unsigned decimal digits without leading zeros |
| 6 | repo | exact `owner/repository` |
| 7 | tag | exact Git tag without `refs/tags/` |
| 8 | commit_sha | lowercase hex |
| 9 | asset_name | exact fixed filename |
| 10 | asset_url | exact canonical browser URL |
| 11 | sha256 | lowercase hex of compressed bytes, from `releases.asset_sha256` |

Lengths isolate field boundaries even for hostile delimiters. Control characters are additionally disallowed. Frame from stored verified fields on the server. Signers must check the publication receipt against independent GitHub facts and hash the asset themselves. Sign the entire byte sequence with pure Ed25519, never a prehash, encoded text or context variant. Any extension requires a new domain and agreement between clients and service.

The golden tuple below lists each field on its own line. The line breaks are outside the values.

```text
kova-pl
foo-bar
1.2.3
false
42
kova-pl/foo-bar
v1.2.3
aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
foo-bar.tar.gz
https://github.com/kova-pl/foo-bar/releases/download/v1.2.3/foo-bar.tar.gz
0000000000000000000000000000000000000000000000000000000000000000
```

Frame lengths are `7,7,5,5,2,15,6,40,14,74,64`. Total 308 bytes, SHA-256 `b32322b1ebdeb8271682cd0183db4e7035dfbe7ba4fbf3ba909a32e5336c856c`. This checksum is a test oracle only.

## Admission and evidence

### GitHub Actions identity

1. Require one bearer token on publish and artifact upload. Apply compact JWS size bounds and strict JSON rules. Require three nonempty canonical unpadded base64url segments, no duplicate members, `alg=RS256` and one nonempty printable ASCII `kid` (≤128 bytes). Allow only `alg,kid,typ,x5t` in the header, `typ` if present must be `JWT`. Ignore a string `x5t`. Reject remote key selectors, embedded keys, critical extensions, alternate encodings and algorithm negotiation. Use the original ASCII `header.payload` as signing input.
2. Pin issuer `https://token.actions.githubusercontent.com` and its [published JWKS location](https://token.actions.githubusercontent.com/.well-known/openid-configuration) `https://token.actions.githubusercontent.com/.well-known/jwks`. Fixed HTTPS origin, certificate and hostname validation, no redirects, 5 s deadline, 256 KiB maximum, ≤64 keys. Reject duplicate key IDs. Select exactly one RSA public key by case-sensitive `kid`. If present, require `alg=RS256`, `use=sig` and `key_ops=["verify"]`. Ignore certificate metadata. Decode minimal unsigned base64url `n,e`, reject zero/leading zero, require an odd 2048–4096 bit modulus and exponent 65537.
3. Cache validated sets in memory per issuer for at most 300 s using monotonic time, honor shorter upstream freshness or no-store. Coalesce refreshes. A miss in a fresh set gets one forced refresh, limited to one per issuer per 30 s. A remaining unknown key or throttled miss fails authentication. On expiry or cold start require a successful fetch. Failed required refresh or malformed upstream key set is `jwks_unavailable`. Never use expired keys or retry signature failures against other keys.
4. Inject a verifier accepting a validated RSA key, signing-input bytes and signature bytes. The only production implementation uses `std.encoding.bases`, `std.math.bigint.BigUint` and `std.crypto`. For modulus width `k = ceil(bit_length(n)/8)`, require exactly k signature bytes and unsigned big-endian integer `s < n`. Recover `s.mod_pow(e,n)` as exactly k big-endian bytes, left zero padded. Compare the **entire** result with `00 01 FF…FF 00 || T` where `T` is hex `3031300d060960864801650304020105000420` followed by the raw 32-byte SHA-256 of signing input. Require exactly `k-3-51` FF bytes and at least eight. Use fixed-width equality (e.g. `ct_eq` over equal-length hex). No ASN.1 tolerance or suffix checks. Release BigUint temporaries on every path. See [RFC 8017 sections 8.2 and 9.2](https://www.rfc-editor.org/rfc/rfc8017.html#section-8.2) and [JWT best practices](https://www.rfc-editor.org/rfc/rfc8725.html).
5. Only after verification consume [Actions claims](https://docs.github.com/en/actions/reference/security/oidc). Require exact `iss` and a single string `aud` equal to configured registry HTTPS origin (no trailing slash), nonempty string `sub`, integer Unix seconds `iat,nbf,exp`, `iat ≤ now`, `nbf ≤ now < exp`, `0 < exp-iat ≤ 600`, no grace. Require canonical decimal strings `repository_id,repository_owner_id`, exact `repository,repository_owner` matching the full name and its owner, `ref=refs/tags/{tag}` and `sha=commit_sha`. No branch or PR ref. Match owner after ASCII fold to namespace and match both numeric IDs against REST and existing pins. Other claims confer no authority. Recheck time and pins at commit. Bearer replay during lifetime is possible. Constrain it to these facts and write-once slots. A token never authorizes a policy change or yank.

### Fixed GitHub asset

Use `std.http` over verified `std.tls`. Only build requests from checked segments. GET on `https://api.github.com/repos/{repo}`, then relative to that resource:

- Require a public repository matching the ID, full name and owner login/ID. Use [exact Git ref](https://docs.github.com/en/rest/git/refs) `/git/ref/tags/{tag}`. Resolve [annotated tags](https://docs.github.com/en/rest/git/tags) via `/git/tags/{sha}` to a commit (≤8 tag objects, reject cycles and other types). Require the final SHA to match JWT and request. Never infer this from `target_commitish`.
- GET [release by tag](https://docs.github.com/en/rest/releases/releases) `/releases/tags/{tag}`. Require published, non-draft, same tag and exact boolean. Enumerate `/releases/{id}/assets?per_page=100&page=N` from 1 through first short page, max 10 pages, fail closed on truncation or duplicate IDs. Require exactly one matching uploaded name, size in range and exact `browser_download_url` equal to the canonical URL and request. Never follow a submitted URL. Record numeric release and asset IDs. If a GitHub digest is present and non-null, require `sha256:` plus the same digest.
- Download [the asset by ID](https://docs.github.com/en/rest/releases/assets) at `/releases/assets/{id}` with octet-stream accept and identity encoding. Allow 200 or one 302 to exact HTTPS host `release-assets.githubusercontent.com` or `objects.githubusercontent.com` on 443. No userinfo, fragments, IP literals or forwarding credentials. Restrict egress to public addresses at connection time. Disallow redirects elsewhere, including REST metadata calls. Limit metadata to 2 MiB per response, 10 s per request and 120 s total for evidence. Reject non-identity content encoding. Read at most the asset limit plus one detection byte, check gzip magic `1f 8b 08`, exact observed size and SHA-256 of compressed bytes. A bounded request-local RAM buffer with `sha256_hex_bytes_buf` is sufficient. Release immediately on every exit. No decompression, package inspection, spooling, caching or retransmission. Clients must still validate archive structure and safe extraction.
- Recheck repo, peeled ref, release and selected asset identity/metadata after download, fail on drift. Commit only verified facts. For artifact uploads recheck live identity, tag, release and asset metadata against the stored release without a second archive download. Network evidence stays outside storage locks. A concurrent registration or yank wins according to transaction order.

## Authority, time and visibility

Policy and yank commands are offline administrative operations on the exclusively mounted store, using the same transaction engine as the service. Stop the serving writer first. The deployment authenticates and authorizes a named operator through host access controls. Record that principal and a mandatory reason. Verify owner control and numeric ID out of band at enrollment. No internet admin endpoint, self-enrollment by a publishing workflow or private signing key on the registry.

- Require an explicit org policy before first publication. No missing-policy fallback to zero. A package override can be established before first publish using the normalized scope. It selects an explicit subset of org keys. For each channel independently use the greater of org and package minima. Without an override inherit the entire org policy. Both minima are integers 0–64. The current key set at each scope contains up to 64 **active** distinct keys. Effective membership is the intersection. A smaller key set than the minimum deliberately blocks promotion, including after emergency revocation.
- Each operator command replaces one scope at the expected revision, with the full desired active key set and both minima. Diff against the previous revision. Add at the transaction time `valid_from`, preserve surviving windows, close removed keys at `revoked_at`. Use half-open intervals `[valid_from, revoked_at)`, null end means infinity. No backdating, future activation or resurrection of a revoked key in the same scope. Retain closed windows in history. Package-selected keys must be active at org scope on addition. Org revocation takes effect across all packages even if still selected. Effective start is the later start and effective end the earlier non-null end. An override persists once created. Each revision, including enrollment, writes its immutable audit entry in the same commit. A stale expected revision or no-op fails without a write.
- Server UTC microseconds determine receipt and decision times, never a signer-supplied timestamp. Serialize with strictly increasing transaction times. Wait for the next tick if equal, fail closed on clock rollback. Key identity is the raw 32-byte public key. Use strict [Ed25519](https://www.rfc-editor.org/rfc/rfc8032.html) via `std.crypto.ed25519.verify`, checking widths, canonical encodings, prime-order points, scalar range and equation. Invalid signatures never enter storage.
- For pending release R at transaction time T, use current effective policy P. Count distinct verified rows for R with receipt ≤ T whose key's **current effective interval contains both receipt and T**. Earlier outsider signatures cannot acquire weight by later enrollment. A revoked key cannot help promote a still-pending version. A newly enrolled key can sign an older pending release after enrollment. One row per key is final, so a key submitted too early cannot refresh its receipt by replay. Check both minima and key eligibility from the same revision pair.

| Input under writer serialization | Decision and atomic outcome |
|---|---|
| New verified version | Reserve package spelling, repository and version, insert pending. Evaluate immediately with an empty set. Only the selected minimum of zero promotes. |
| Verified open signature on pending | Deduplicate by release and key. Insert every new verified row including outsiders. Recompute from rows. Promote iff count ≥ selected minimum. |
| Policy revision | Reevaluate every affected pending version in this commit, even for a threshold-only change. No background gap. |
| Promotion | Freeze `visible_at`, effective policy with source revisions and **all** eligible signatures at that instant, including those beyond quorum. Publish indexes and any staged artifacts together. |
| Verified signature on visible | Deduplicate and record for audit. Recompute current pending-rule count for internal diagnostics only. Visibility and the approved evidence set stay frozen. |
| Policy change after visibility | Recompute the current eligible count for diagnostics only. Apply the new policy to future decisions. Historical evidence and release visibility are unchanged. Use an explicit yank to withdraw trust. |
| Operator yank on pending or visible | Append one event, set terminal `yanked` and deindex atomically. Preserve prior evidence if any. Reject further writes. No unyank or delete. |

Example with thresholds 2/1 and keys A,B. One A receipt promotes a prerelease immediately. A stable version with A stays pending. Revoking A leaves the prerelease verifiable. B alone cannot promote the stable version until the stable floor drops to one or another eligible key signs. An outsider signature survives for audit throughout.

## Reads, artifacts and consistency

One decision snapshot defines which signatures are valid for the immutable attestation. Later uploads cannot change its bytes. Resolve through the revalidating package list before every fresh install. Check visible status, requested identity, channel and repository, reconstruct the payload, verify **all** included signatures and their distinct eligible keys against the frozen windows, enforce the selected minimum and any stronger local pins. Reject inconsistent or insufficient evidence. Fetch directly from the canonical GitHub URL with bounded transport, compare size and digest before extraction. A lockfile can retain historical evidence. A cached proof alone says nothing about current availability or yank status.

Store optional write-once `docs` (Markdown source) and `ai_index` (structured symbol data) slots after digest, schema, size and matching publisher checks. Store no arbitrary bundle. Return Markdown as escaped data inside JSON for safe text rendering, with raw HTML and active content disabled. No HTML route in this phase. The [sandbox rules](API_CONTRACT.md#rendering-boundary) apply before adding one. Never feed examples into a privileged interpreter. An inverted symbol lookup derives only from visible AI slots and must join against current state before returning a hit. Promotion, artifact attachment and yank update projections in the same transaction. Never publish a pending cache entry, validator, existence hint on GET or search count.

Use content ETags and split mutable discovery from immutable proof and artifact bytes. Recheck eligibility before returning 304. The deployment purges yanked resources from controlled caches, including aliases. The offline operator exports yank events through the local admin mode for this purpose. Already delivered immutable bytes may survive a yank. Only the revalidating list can authorize a new resolution. See [cache semantics](API_CONTRACT.md#caching-and-responses).

## Storage and execution

`Storage` offers consistent read views and serialized domain commands returning committed receipts or typed faults. Use one exclusive process per store, one writer and `std.sync`-protected indexed state. Copy a bounded read projection under lock, serialize after release. Perform network calls, asset hashing, signature verification and artifact parsing outside the transaction. Bind verified inputs to immutable identity and recheck mutable preconditions under the writer. No callbacks to the router, external services or user code during a commit. A writer may block on durable I/O. Avoid holding a non-suspending guard over asynchronous work.

Plan all changes including indexes before persistence, sync the WAL and committed boundary, then publish state and acknowledge. Quarantine on uncertain I/O. A verified atomic snapshot accelerates replay. [Schema and recovery](SCHEMA.md) define a pure `std.fs` implementation with fixed preprovisioned files and no dependence on an external rename, truncate, database or locking library. A future SQL adapter must enforce the identical atomic decisions under serializable isolation, including scope-wide reevaluation. The [logical DDL](../schema/registry_schema.sql) is a review and conformance aid.

## Module DAG and Step 2 verification

All paths below are relative to `src/`, without file extension. Every ID is one independently assignable leaf. **Imports are exactly the earlier IDs listed** plus necessary stdlib. No sibling imports via barrels, reverse edges, implicit singleton state or transport types in the domain. Inject ports as typed arguments. Where a consumer uses a supplied function it imports the port, never its adapter. Keep each DeepSeek assignment to one row, its declared contracts and deterministic fixtures. Split oversized internals privately without changing the public DAG.

Annotation profiles are per declaration. **V** uses `@derive` for supported value recipes, `@json` only for wire mappings and `@must_use` for fallible results. **P** targets `@pure` and `@must_use` on deterministic decisions. **B** adds `@no_alloc` and `@no_suspend` only to proven bounded scalar or slice checks. **C** marks fallible codecs/crypto `@must_use`, with `@pure` only where the entire call graph permits it. **I** applies `@io` to effectful operations, `@must_use` to results and `@unique` to owning resources. **L** uses `@must_use` for in-memory operations and `@no_suspend` on proven synchronous lock callbacks. Do not promise allocation freedom for JSON, hashing, buffers, BigUint or collections.

| ID | Module | Imports | Profile and single responsibility |
|---|---|---|---|
| 01 | core/fault | — | V typed errors and safe details |
| 02 | core/model | — | V identities, seven row types, evidence and snapshots |
| 03 | core/limits | — | B bounds and checked sizes |
| 04 | domain/identity | 01,02,03 | B ASCII grammar and collision predicate, C normalization |
| 05 | domain/version | 01,03 | B SemVer parsing and order |
| 06 | codec/binary | 01,03 | C hex, base64url and byte lengths |
| 07 | codec/json | 01,03 | C strict parsing and canonical emission |
| 08 | crypto/digest | 06 | C SHA-256 conversions and equality |
| 09 | domain/payload | 02,06 | C frame validated evidence |
| 10 | crypto/ed25519 | 01,06 | C strict single-key verification |
| 11 | domain/policy | 01,02,03 | P revisions, effective windows and floors |
| 12 | domain/visibility | 02,11 | P count, freeze and terminal transitions |
| 13 | domain/solver | 01,02,03,04,05 | P dependency and metadata checks |
| 14 | domain/artifact | 01,02,03,07,08 | C validate Markdown and AI slots |
| 15 | ports/rsa | 01 | V key, input and verifier contract |
| 16 | crypto/rs256 | 01,06,08,15 | C PKCS#1 and BigUint only |
| 17 | oidc/jws | 01,03,06,07 | C compact envelope and header |
| 18 | oidc/jwks | 01,06,07,15 | C validate keys and select kid |
| 19 | oidc/claims | 01,02,04,07 | P claim checks with supplied time and audience |
| 20 | ports/upstream | 01,02,15 | I clock, key source and GitHub evidence contracts |
| 21 | net/https | 01,03 | I bounded TLS fetch and redirect restrictions |
| 22 | net/key_cache | 01,18,20,21 | I coalescing and expiry |
| 23 | github/metadata | 01,02,04,07,21 | I REST identity, tag traversal and asset selection |
| 24 | github/evidence | 01,02,03,08,20,21,23 | I download, compare and recheck |
| 25 | app/authenticate | 01,02,15,17,19,20 | I verified job identity |
| 26 | ports/storage | 01,02 | V commands, views (including local yank history) and receipts, I storage contract |
| 27 | store/index | 02,05 | L keys, ordering, pending and symbol indexes |
| 28 | store/decide | 01,02,04,11,12,26,27 | P transaction preconditions and change plan |
| 29 | store/frames | 01,02,06,07,08,26 | C WAL, commit boundary and snapshot codec |
| 30 | store/files | 01,29 | I synced writes and bounded reads |
| 31 | store/recover | 01,02,04,05,09,10,13,14,27,28,29,30 | I validate rows, reverify proofs and artifacts, replay and rebuild |
| 32 | store/local | 01,02,20,26,27,28,29,30,31 | I serialized Storage adapter |
| 33 | app/publish | 01,02,04,05,13,20,25,26 | I publish orchestration |
| 34 | app/sign | 01,02,09,10,26 | I verify stored payload and submit receipt |
| 35 | app/attach | 01,02,14,20,25,26 | I authenticated artifact command |
| 36 | app/admin | 01,02,04,06,07,26 | I operator-only policy, yank and purge export |
| 37 | app/query | 01,02,26 | I visibility-gated reads and health |
| 38 | http/wire | 01,02,03,04,05,06,07,26 | C routes, parameters and DTOs |
| 39 | http/response | 01,07,08 | C fault mapping, caching and content headers |
| 40 | http/serve | 03,33,34,35,37,38,39 | I admission limits, dispatch and responses |
| 41 | main | 16,20,22,24,32,36,40 | I configuration, clock, wiring and mutually exclusive modes |

Use only the 0.5.0 public inventory as pinned by the local compiler checkout `docs/annotations.md`. The 18 names are `@allow`, `@annotation`, `@cfg`, `@deny`, `@deprecated`, `@derive`, `@expect`, `@export`, `@hot`, `@io`, `@json`, `@must_use`, `@no_alloc`, `@no_suspend`, `@pure`, `@repr`, `@test` and `@unique`. No `@requires` or `@ensures` (E0920). Express preconditions with validated values and explicit errors, postconditions through `@test` fixtures. Check annotation legality against the pinned compiler before accepting Step 2. No custom schemas required.

## Fault taxonomy and review gates

`core/fault` carries a stable code, optional safe field path and private cause. Only `http/response` assigns HTTP status. The [complete mapping](API_CONTRACT.md#errors) distinguishes malformed input, identity, authorization, absence, conflicts, evidence rejection, capacity, dependency failures and unavailable durable state. Local-only faults are `stale_revision`, `invalid_policy`, `invalid_transition`, `clock_rollback`, `corrupt_store` and `uncertain_commit`. The last three stop writes and readiness. Do not serialize exception text.

Step 2 must make these cases expressible with injected ports. Later tests should cover the golden bytes and every single-field mutation, normalization collisions, stable/prerelease disagreement with version spelling, deterministic JWKS rotation and PKCS#1 known answers, bad signatures and claims, changed GitHub facts, duplicate signer races, both thresholds, revoked and late keys, policy-triggered promotion, races with yank, hidden conditional GETs, hostile docs, and crash recovery at each sync boundary. No test needs live credentials.
