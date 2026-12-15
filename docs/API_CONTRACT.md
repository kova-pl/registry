# Registry HTTP contract · v1

Step 1 normative interface. The deployment supplies one HTTPS origin `O` without a trailing slash. Paths below are relative to O. Only the following operations exist. The operator controls policy and yanks locally as specified in [authority and visibility](ARCHITECTURE.md#authority-time-and-visibility). No archive upload, proxy, generic file service, pending GET or public administration route.

| Method and path | Authorization | Success | Cache class |
|---|---|---|---|
| `POST /v1/releases` | Actions | 201 | N |
| `POST /v1/packages/{ns}/{name}/{ver}/signatures` | public | 201, 200 | N |
| `PUT /v1/packages/{ns}/{name}/{ver}/artifacts/{kind}` | Actions | 201 | N |
| `GET /v1/packages/{ns}/{name}` | public | 200, 304 | M |
| `GET /v1/packages/{name}` | public | 200, 304 | M |
| `GET /v1/packages/{ns}/{name}/{ver}/attestation` | public | 200, 304 | I |
| `GET /v1/packages/{ns}/{name}/{ver}/docs` | public | 200, 304 | I |
| `GET /v1/packages/{ns}/{name}/{ver}/ai-index` | public | 200, 304 | I |
| `GET /v1/search/symbols` | public | 200, 304 | M |
| `GET /healthz` | public | 200 | N |

## Wire types

Schemas below use `field:Type` for required JSON members, `T?` for a required nullable value, `[T]` for an array and quoted literals for exact values. `A + B` is a flat union of disjoint object fields. Objects are closed. Reject duplicate members after escape decoding, unknown fields, invalid UTF-8, BOM, unpaired surrogates, NUL, trailing data, depth over 16 (outer object depth 1), fractions, exponents and negative numbers. A boolean is never a number. No implicit coercion. Only defined nullable fields accept null.

- `Bool` is JSON true/false. `UInt` is a canonical nonnegative integer ≤ 2^31−1. `Id` is a **string** of canonical decimal digits, value 1 through 2^63−1, no leading zeros. Use it for GitHub numeric IDs, revisions and `Time` (UTC microseconds since Unix epoch) without JSON precision loss. JWT timestamps use seconds per the [identity profile](ARCHITECTURE.md#github-actions-identity). `Hash` is 64 lowercase hex digits. `Commit` is 40 lowercase hex digits. `Key` and `Sig` are canonical unpadded base64url strings of 32 and 64 decoded bytes respectively. Require zero unused bits and round-trip encoding.
- All regexes match the whole input, ASCII only. `Ns` is a 1–39 byte GitHub owner matching `[a-z0-9]+(-[a-z0-9]+)*`. `Name` is 1–64 bytes matching `[a-z0-9]+([-_][a-z0-9]+)*`. `Canonical` replaces underscores with hyphens. Uppercase package input fails. `Package` is `Name` (implies `kova-pl`) or `Ns/Name`. Fold GitHub owner case only when mapping upstream identities. Responses always use explicit namespaces and normalized names. Registering a second spelling collides.
- `Version` is 1–64 bytes of [SemVer 2.0.0](https://semver.org/spec/v2.0.0.html) core and optional hyphen prerelease, no build suffix. Core has three decimal integers ≤ 2^31−1. Prerelease identifiers are nonempty dot-separated `[0-9A-Za-z-]+`. No leading zeros on core or numeric prerelease identifiers except zero. Compare numeric identifiers by length then digits. `Tag` is the version or `v` followed by it. Channel is solely the GitHub boolean. `Repo` is the case-preserving GitHub owner (same grammar ignoring case), slash, then 1–100 bytes `[A-Za-z0-9_.-]+` excluding `.` and `..`.
- `File` matches `[A-Za-z0-9][A-Za-z0-9_.-]*\.tar\.gz`, ≤128 bytes. `Url` is exactly `https://github.com/{repo}/releases/download/{tag}/{asset_name}` via literal substitution. No escaping, query, fragment, credentials, port, extra slash or redirect target in this value.
- `Text(n)` is a nonempty UTF-8 string at most n bytes after JSON decoding, no C0 controls or DEL except TAB and LF in explicitly multiline fields. No Unicode normalization. `Token` matches `[A-Za-z0-9_.-]{1,64}`. `Range` is a Version with optional single prefix `=`, `^`, `~`, `>=`, `>`, `<=` or `<`. Unprefixed means exact. Tilde stops before next minor, caret before the next increment of the leftmost nonzero core component (patch for all zeros). Ordered comparisons use SemVer precedence. Provider channel selection is separate.
- `License` is an SPDX expression ≤256 ASCII bytes. Phase 1 accepts standard listed [SPDX 3.25.0](https://github.com/spdx/license-list-data/releases/tag/v3.25.0) license IDs, optionally ` WITH ` and a listed exception ID, joined by ` AND ` or ` OR `, with grouping parentheses and depth ≤8. Use exact case, one space on each side of operators, no other spaces, WITH binds first then AND then OR. No LicenseRef, custom or unknown IDs. Use a pinned data set for validation.
- Paths use exact literal segments, `ns:Ns`, `name:Name`, `ver:Version` and `kind` one of `docs` or `ai_index`. Reject percent escapes in paths, dot segments, backslashes, repeated or trailing slashes. Validate before any proxy normalization. Query strings use unique listed keys only, strict percent decoding once and UTF-8, no plus-to-space conversion. Booleans are literal lowercase `true` or `false`. Integers are canonical decimal. No query parameters unless explicitly listed.

### Transport and limits

GET has no body. Writes require `Content-Type: application/json` (optional `charset=utf-8` only) and identity encoding. Count actual body bytes before parsing, including whitespace. Reject conflicting framing. Actions requests require exactly one `Authorization: Bearer <compact-JWS>` with audience O. Follow the full [JWKS and claims rules](ARCHITECTURE.md#github-actions-identity). Public requests need no credentials and derive no privilege from them. Do not forward authorization or cookies. Ignore cookies and never set them.

| Limit | Maximum |
|---|---|
| Request target / total headers / compact bearer | 2 KiB / 32 KiB / 16 KiB |
| Publish JSON including solver metadata / signature JSON | 64 KiB / 1 KiB |
| Compressed package asset on GitHub | 1–33,554,432 bytes (32 MiB), checked against streamed bytes |
| Docs PUT / AI PUT, entire body | 1 MiB / 2 MiB |
| Stored canonical Markdown object / AI object | 1 MiB / 2 MiB, one slot of each kind per version |
| Concurrent archive verifications | 2 per process |
| Per source IP per fixed UTC minute | 30 Actions writes, 120 signature POSTs, 600 public reads, independent counters |

Use the trusted edge's client IP, otherwise peer IP. Reject excess before expensive work. Health is exempt. Bound aggregate storage operationally and fail closed on exhaustion. Valid signers never displace past signatures. KiB and MiB use powers of 1024.

## Shared objects

```text
Evidence = {
  namespace:Ns, name:Canonical, version:Version, prerelease:Bool,
  repository_id:Id, repo:Repo, tag:Tag, commit_sha:Commit,
  asset_name:File, asset_url:Url, sha256:Hash
}
Dependency = {package:Package, requirement:Range}
Solver = {deps:[Dependency], kova_version:Range, targets:[Token], license:License}
Window = {pubkey:Key, valid_from:Time, revoked_at:Time?}
Policy = {
  org_revision:Id, package_revision:Id?,
  release_min_signers:UInt, prerelease_min_signers:UInt, keys:[Window]
}
Proof = {pubkey:Key, signature:Sig, received_at:Time}
Page = {next_offset:UInt?}
```

At most 128 distinct dependencies by canonical package key, no direct self dependency. Normalize bare and underscored inputs. Return dependencies sorted by canonical `namespace/name`. At most 32 distinct targets in ASCII lexical order on output, empty means all. `Policy` gives effective thresholds (0–64) and eligible key windows at decision time (≤64). Null package revision denotes inheritance. Sort keys and proofs by unsigned raw public-key bytes. Signatures cover only `Evidence`, serialized by the [eleven-frame rule](ARCHITECTURE.md#identity-and-bytes-to-sign).

## Publish

`POST /v1/releases` takes `Publish`. All fields required. The split namespace and name of the returned Evidence replace the input `package`.

```text
Publish = Solver + {
  package:Package, version:Version, prerelease:Bool, repository_id:Id,
  repo:Repo, tag:Tag, commit_sha:Commit, asset_name:File, asset_url:Url, sha256:Hash
}
Published = {
  evidence:Evidence, asset_size:UInt, state:"pending"|"visible",
  published_at:Time, min_signers:UInt
}
```

Require repository and owner ID pins, matching tag job, matching published GitHub Release and verified asset per [admission](ARCHITECTURE.md#fixed-github-asset). A community bearer using a bare name fails owner authorization. A missing enrollment blocks publication. Insert package if needed and reserve the canonical version in one transaction. Return **201** Published, with the selected threshold at commit. Only zero yields visible immediately. The publisher can distribute Evidence to signers without exposing a pending read endpoint. Every repeat, even identical, is a conflict. Neither publish nor artifact upload accepts a maintainer signature.

Route faults include `invalid_metadata`, `invalid_identity`, `invalid_token`, `claim_mismatch`, `policy_required`, `repository_mismatch`, `name_collision`, `version_exists`, `release_mismatch`, `asset_mismatch`, `digest_mismatch`, `asset_too_large`, `jwks_unavailable` and `github_unavailable`.

## Submit a signature

`POST /v1/packages/{ns}/{name}/{ver}/signatures` accepts `{pubkey:Key, signature:Sig}`. Resolve registered pending or visible releases, reconstruct bytes from storage and verify before looking for a duplicate. Never accept supplied timestamps or replacement payloads. The endpoint deliberately allows a signer with coordinates to submit to a pending version. It does not disclose signer lists, state or policy.

- **201** `{recorded:true}` on a new verified key, including outsiders and late signatures.
- **200** `{recorded:false}` on another verified submission by the same key. Keep the first bytes and timestamp. An invalid retry still fails.
- `not_found` for absent or yanked releases. `invalid_signature` for failed cryptographic verification. `invalid_input` for a malformed key or signature encoding.

Commit verification evidence, recomputation and any promotion together. Only frozen approval signatures appear in attestations.

## Upload a versioned artifact

`PUT /v1/packages/{ns}/{name}/{ver}/artifacts/{kind}` accepts `{sha256:Hash, content:Docs}` for `docs` or `{sha256:Hash, content:AI}` for `ai_index`. Hash the exact canonical JSON encoding of **content only** as defined in [storage encoding](SCHEMA.md#canonical-json). Verify before insertion. Reject unknown fields. PUT on a pending version stages privately. PUT on a visible version makes the slot immediately readable. The caller must prove the same GitHub job identity constraints for the stored repository, tag and commit. Another run meeting these constraints is sufficient.

```text
Docs = {format:"markdown", markdown:Text(1048576)}
Symbol = {
  name:SymbolName, kind:"function"|"type"|"method"|"constant"|"trait"|"module",
  signature:Text(4096), effects:[Effect], error_codes:[Token], examples:[Text(8192)]
}
AI = {schema_version:1, symbols:[Symbol]}
```

Markdown, examples and signatures are multiline. `SymbolName` is 1–256 bytes of dot-separated ASCII identifiers matching `[A-Za-z_][A-Za-z0-9_]*` per segment. `Effect` matches `@[a-z][a-z0-9_]{0,62}`, including `@io` and `@no_alloc`. Allow up to 32 distinct effects, 64 distinct error codes and 4 minimal runnable example strings per symbol. At most 4096 public symbols, unique by `(name,kind,signature)`. Preserve array order. Publishers are responsible for completeness, public status and runnable examples. Registry validation is structural, with no code execution. Treat payloads as untrusted data even after integrity verification.

Return **201** `{kind:"docs"|"ai_index", sha256:Hash, size_bytes:UInt}` over canonical content. All repeats give `artifact_exists`. Other faults include `not_found` for absent or yanked versions, `invalid_token`, `claim_mismatch`, `repository_mismatch`, `release_mismatch`, `asset_mismatch`, `jwks_unavailable`, `github_unavailable`, `invalid_artifact`, `digest_mismatch` and `payload_too_large`.

## Resolve versions

`GET /v1/packages/{ns}/{name}` or `GET /v1/packages/{name}` (same result for `kova-pl`). Optional `include_prerelease=false`, `include_yanked=false` and paging. Both flags default false. True widens the corresponding dimension. Only a previously visible version may appear marked yanked. Never reveal a yanked pending version. Filter before paging. Order by descending SemVer precedence. No matching version before paging gives `not_found`, including pending-only and prerelease-only under default filters.

```text
VersionRow = Solver + {
  version:Version, prerelease:Bool, yanked:Bool, visible_at:Time,
  repository_id:Id, repo:Repo, commit_sha:Commit, sha256:Hash, asset_size:UInt,
  docs_sha256:Hash?, ai_index_sha256:Hash?
}
PackagePage = Page + {namespace:Ns, name:Canonical, versions:[VersionRow]}
```

**200** PackagePage. A missing slot has null digest. A marked row is historical metadata only. Clients must omit it from fresh resolutions. No field from a pending decision participates in response bytes.

Paging for package and search accepts `limit` 1–100 (default 20), `offset` 0–2,147,483,647 (default 0). Return up to limit results from the zero-based filtered offset. `next_offset` is offset plus returned count when more remain, otherwise null. Offset past the end yields an empty page. Each request sees one committed state. Concurrent changes can shift later pages.

## Verify a release

`GET /v1/packages/{ns}/{name}/{ver}/attestation`. No parameters. **200** Attestation for an exact visible version, including explicit prereleases. Otherwise `not_found`.

```text
Attestation = Evidence + {
  payload_version:"kova-registry-release-v1", asset_size:UInt, visible_at:Time,
  policy:Policy, signatures:[Proof]
}
```

The policy and **all** valid whitelisted proofs are those at promotion, with no quorum truncation. Zero minimum can yield an empty list. Subsequent signatures remain audit data. Check the requested coordinates and package row against the evidence, then reconstruct the exact signed bytes. Check each unique signer against the snapshot and require `valid_from ≤ received_at ≤ visible_at` and `visible_at < revoked_at` when present. Verify every Ed25519 proof and enforce both channel minimum and any client pins before trusting the asset. Compare downloaded byte count and SHA-256 before unpacking. Do not use an immutable response as evidence against a subsequent yank.

## Read docs and AI data

- `GET /v1/packages/{ns}/{name}/{ver}/docs` returns **200** Docs.
- `GET /v1/packages/{ns}/{name}/{ver}/ai-index` returns **200** AI, the `ai_index.json` representation.

No parameters. Body is the canonical content alone, matching the slot digest. Both require an exact visible version and present slot, otherwise `not_found`. Explicit prereleases are allowed. No raw Markdown media type or HTML negotiation.

### Rendering boundary

Serve docs and AI JSON with `Content-Security-Policy: default-src 'none'; script-src 'none'; style-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; sandbox` and `X-Frame-Options: DENY`. Render source as text with escaping. Do not insert publisher strings as DOM markup. Never dereference embedded links or resources on the server.

Any future HTML renderer must live on a separate cookieless origin under a different registrable domain, with no shared credentials, API CORS grants or service workers. Apply the same visibility, cache and conditional-request gate there. Only generate escaped, allowlisted static markup. Reject inline scripts, event handlers, raw HTML, active URLs, forms, embeds, SVG and cross-site loads. Require these response headers even on revalidation:

```http
Content-Type: text/html; charset=utf-8
Content-Security-Policy: default-src 'none'; style-src 'none'; script-src 'none'; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; sandbox
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
Referrer-Policy: no-referrer
Cross-Origin-Resource-Policy: same-origin
```

## Symbol search

`GET /v1/search/symbols?q={text}` requires one `q` matching `[A-Za-z0-9_.]{1,128}`. Optional `include_prerelease=false` and paging as above. Perform ASCII case-insensitive literal substring matching on Symbol.name. Only visible versions with AI slots qualify. Include all matching stable versions by default. Sort by original symbol name, namespace, canonical package name, descending SemVer, kind then signature (ascending UTF-8 bytes except version). Never include yanked or pending results. **200** SearchPage even with zero hits. Invalid search or paging gives `invalid_query`.

```text
Hit = {
  namespace:Ns, name:Canonical, version:Version, prerelease:Bool,
  symbol:SymbolName, kind:Symbol.kind, signature:Text(4096), ai_index_sha256:Hash
}
SearchPage = Page + {results:[Hit]}
```

`Symbol.kind` uses the same enum as Symbol. Signature text retains its multiline allowance.

## Health

`GET /healthz` takes no parameters. **200** `{"status":"ok"}` only after successful recovery with a usable writer and healthy clock. Otherwise **503** `storage_unavailable`. No upstream requests, statistics, environment details or version disclosure.

## Caching and responses

Use `Content-Type: application/json` for all bodies, uncompressed UTF-8 canonical JSON, `X-Content-Type-Options: nosniff` and `Referrer-Policy: no-referrer`. No content negotiation, ranges or credential-dependent representations. Cache keys include scheme, authority, exact path and entire query. Never drop filter, search or paging dimensions. Reject invalid requests before cache lookup. No stale-on-error serving.

| Class | Cache-Control | ETag |
|---|---|---|
| N, including all errors | `no-store` | absent |
| M, mutable discovery | `public, no-cache, max-age=0, must-revalidate` | strong |
| I, immutable evidence and artifacts | `public, max-age=31536000, immutable` | strong |

Strong ETag consists of a double quote, `sha256-`, lowercase SHA-256 hex of actual response bytes and a closing double quote. No content transformations by CDN. M and I accept `If-None-Match` with `*` or comma-separated quoted entity tags. Use weak comparison for GET. Malformed condition gives `invalid_input`. On a match return **304** with the same ETag, caching and applicable security headers, no body. Ignore cache validators on N. Reauthorize visibility and slot presence before checking a validator at origin. A hidden resource always returns the same uncacheable 404 as a missing one, even with an old validator.

Tag controlled CDN entries by canonical release identity across spelling aliases. The deployment consumes a local, operator-only export of yank events in ascending event time. Each line is canonical JSON with fields `namespace:Ns, name:Canonical, version:Version, yanked_at:Time` followed by LF. Invalidate the matching entries on yank. Retry from the durable event list after failure. Repeated invalidation is safe. This export is outside HTTP and excludes actor and reason. Never rely on purge for correctness. Fresh immutable copies can outlive withdrawal under [RFC 8246](https://www.rfc-editor.org/rfc/rfc8246.html). Revalidate package status on each fresh resolution. Cached bytes never authorize a new install alone.

## Errors

One JSON shape `{"error":{"code":"not_found","message":"Resource unavailable","field":null}}`. `code` is a stable value below, `message` a safe Text(160) for humans and `field` null or a schema field name (Text(64)). Never echo values, upstream bodies, keys, internal paths or tokens. Missing and hidden resources use the literal example above. Clients branch on code. All routes share framing, validation, limit, rate, availability and internal errors where applicable.

| HTTP | Code | Condition |
|---|---|---|
| 400 | `invalid_input` | framing, JSON, shape, path syntax, encoding or validator |
| 400 | `invalid_query` | missing, repeated, unknown or invalid parameter |
| 401 | `invalid_token` | absent, malformed, expired or unverifiable bearer, wrong issuer or audience. Send `WWW-Authenticate: Bearer` |
| 403 | `claim_mismatch` | authenticated job lacks owner, repo, ref or commit authority |
| 403 | `policy_required` | namespace unenrolled |
| 404 | `not_found` | absent route, release, package, slot or suppressed state |
| 405 | `method_not_allowed` | known route, unsupported method. Include `Allow` from route table |
| 409 | `repository_mismatch` | pinned owner ID, full name or repository ID changed |
| 409 | `name_collision` | alternate registered spelling |
| 409 | `version_exists` | immutable version reserved |
| 409 | `artifact_exists` | write-once slot occupied |
| 413 | `payload_too_large` | body or canonical slot limit |
| 413 | `asset_too_large` | GitHub compressed size limit |
| 414 | `target_too_long` | request target exceeds limit |
| 415 | `unsupported_media_type` | unsupported request media type or encoding |
| 422 | `invalid_identity` | publish coordinate, tag, filename or URL grammar |
| 422 | `invalid_metadata` | solver constraints |
| 422 | `release_mismatch` | GitHub repository unavailable as public, missing or moved tag, wrong commit, draft, missing release or channel mismatch |
| 422 | `asset_mismatch` | missing, ambiguous or changed asset, invalid size, magic, URL or redirect |
| 422 | `digest_mismatch` | upstream or submitted digest differs from computed bytes or stored digest |
| 422 | `invalid_signature` | well-formed submission fails Ed25519 verification |
| 422 | `invalid_artifact` | content schema, semantic bounds or uniqueness |
| 429 | `rate_limited` | minute budget exhausted or download concurrency full. Send `Retry-After` in seconds until next window or 1 for concurrency |
| 431 | `headers_too_large` | header limit |
| 502 | `github_unavailable` | upstream TLS, deadline, quota, malformed, truncated or failed REST/download response outside semantic mismatches |
| 503 | `jwks_unavailable` | required key refresh failed |
| 503 | `storage_unavailable` | recovery, clock, capacity, sync or uncertain commit |
| 500 | `internal_error` | unclassified fault |

Process transport and routing limits first, then body syntax and schema, required authentication, semantic evidence and transaction conflicts. For publication under lock check identity bindings, spelling then version. A lost write response or 503 after sync can leave a durable write. Reconcile by coordinates. Duplicate signatures are safe to retry. Repeated publish and PUT never overwrite.
