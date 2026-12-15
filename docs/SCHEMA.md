# Registry storage contract · v1

The [reference SQL](../schema/registry_schema.sql) specifies column names, physical scalar mappings, nullability, checks, keys and indexes for exactly seven logical relations. It runs in an empty SQLite 3.38+ database with JSON support for review. The production Step 4 backend uses Kova 0.5.0, indexed memory and local files. No SQL runtime dependency. The constraints here apply to both backends, including predicates that require a transaction, cryptographic verification or structured-data validation.

## Relations

Use bytewise text equality and positive signed 64-bit IDs. GitHub IDs come from verified evidence. A new local policy, release or package uses its creating transaction sequence as ID. A first publication therefore has equal package and release IDs in separate domains. One timestamp per transaction, UTC microseconds, strictly increasing. All times and IDs must fit 1 through 2^63−1. Boolean `prerelease` maps to 0/1 in SQL. All other wire field domains, array shapes and byte caps come from [wire types](API_CONTRACT.md#wire-types). No archive bytes, bearer token, upstream response dump, private key or signed download redirect belongs in any relation, derived index, WAL or snapshot.

| Relation | Primary key | Additional uniqueness and references | Change rule |
|---|---|---|---|
| `packages` | `package_id` | unique `(namespace,name)` and `(package_id,repository_id,repo)`. `(enrollment_id,namespace,owner_id)` references the org's first policy | permanent spelling and GitHub binding |
| `releases` | `release_id` | unique `(package_id,version)`. `(package_id,repository_id,repo)` references packages | insert pending, one possible promotion, one possible yank |
| `signatures` | `(release_id,signer_pubkey)` | release FK | append verified first receipts only |
| `whitelist_policies` | `policy_id` | unique `(namespace,scope_name,revision)` and `(policy_id,namespace,owner_id)`. Nullable `previous_policy_id` self FK and deferred `policy_id` audit FK | append one complete revision per change |
| `whitelist_audit_log` | `policy_id` | policy FK, mandatory one-to-one | append in same commit as its revision |
| `yank_events` | `release_id` | release FK | append once, terminal |
| `release_artifacts` | `(release_id,kind)` | release FK | insert each kind at most once |

No deletes, replace/upserts, cascading updates or ID reuse. Enable foreign keys and recursive triggers on every SQL connection. Deny direct table writes outside the adapter. SQL triggers protect row immutability, revision chaining, event-driven yank, stage ordering and receipt gates. The adapter additionally checks complete grammars, normalization, policy authority, key windows, time order, signatures, hashes, artifact structure and every cross-row invariant below. A successful raw INSERT alone is insufficient evidence of a valid application transaction.

### Package and immutable version

- Store `namespace` in lowercase, `name` with underscores replaced by hyphens, and `first_spelling` as the input name component alone. Resolve aliases before indexing. Only the same original spelling can publish again. `created_at` equals the first release's `published_at`. Pin `owner_id`, `repository_id` and exact `repo`. Enrollment must match the owner. A package override may predate the package so its scope uses the natural key.
- Join the package for namespace and name. The remaining Evidence fields are direct release columns, mapping `sha256` to `asset_sha256`. `github_release_id` and `github_asset_id` bind the observed GitHub objects. Store compressed `asset_size` and exact canonical URL. Persist `deps` and `targets` as normalized canonical JSON arrays and `kova_version` and `license` as validated strings. Never update any of these, even to correct a mistake.
- Only `state,visible_at,policy_json,proofs_json` may change. For pending, all three snapshot columns are null. On promotion set all three once in one update. `policy_json` is the effective API Policy object including both source revision numbers where applicable. `proofs_json` is the complete ordered Proof array, including `[]` for no eligible receipts. Each proof must match a verified signatures row exactly. Validate the policy by looking up the revisions at this package's scopes. After a yank preserve all three columns exactly, including nulls for a version never made visible. Use `visible_at` presence to distinguish these histories. A yank event exists iff state is yanked.

### Authority and audit

`scope_name=""` is org scope. Other values are canonical names. Current policy is greatest revision per `(namespace,scope_name)`. Revisions start at 1 and increase by one. Only the first has null predecessor. Policy ID is a global transaction number, distinct from the local revision number. The org enrollment pins `owner_id` for all revisions and subordinate scopes. Gate both channels on an explicit enrollment. No default trust, date scheduling, implicit override removal or reopening of a closed key window.

A replacement takes namespace, scope, owner ID, both thresholds, desired active public keys, expected prior revision (0 for creation), authenticated `actor:Text(128)` and `reason:Text(512)`. Apply the [policy rules](ARCHITECTURE.md#authority-time-and-visibility) at `changed_at`. Persist `keys_json` as a sorted array of active Window objects in this scope with null ends. Preserve `valid_from` of retained keys. The matching audit entry stores actor, reason and `revoked_json`, a sorted Window array containing exactly predecessor keys removed at this change, with their original starts and `revoked_at=changed_at`. Use raw-key order. Empty arrays for no active keys or no removals. The pair of immutable policy rows linked by predecessor gives the complete before/after values. Joining the audit row to its policy supplies scope, timestamp and thresholds even for a threshold-only edit. Search all earlier closed intervals for forbidden key reuse.

Intersect an override with the latest org set, taking the later start and earlier end for each shared key. The two effective thresholds are independent componentwise maxima. A package selection invalidated by org revocation stays recorded locally but contributes no effective key. Never relax thresholds automatically when capacity falls. For a pending candidate at T, take one verified signature per raw key with `valid_from ≤ received_at ≤ T` and `revoked_at` absent or strictly greater than T. Receipt is always after publication. Count only keys in that effective set. No signer-provided time. Key removal therefore blocks unfinished approvals without rewriting a previously frozen decision.

### Receipts, events and artifacts

- Verify Ed25519 against the exact stored payload before deduplication. Persist raw key bytes, signature and server receipt time, including outsiders. A duplicate changes no row and consumes no sequence. There is no mutable `is_whitelisted` flag or independent counter to drift from policy. Reconstruct eligibility using revision history.
- `yank_events` stores authenticated actor, reason (same limits as audit) and `yanked_at`, strictly later than all earlier events. Insert the event to perform the SQL transition. In memory apply the same event and release state together. Keep receipts and artifacts for history. Nothing can reoccupy a yanked slot.
- `release_artifacts.kind` is `docs` or `ai_index`. `content` contains the exact canonical JSON bytes of the validated Docs or AI object as UTF-8 text. Store SHA-256 over those bytes, byte count and `uploaded_at`. Enforce respective 1 MiB and 2 MiB caps before commit. A matching hash never bypasses authorization or write-once checks. Recompute digests on loading. AI symbol postings derive from the stored object. No eighth table.

## Command boundary and concurrency

Storage reads obtain one committed sequence. The internal signing lookup can load hidden evidence by exact coordinate. Public queries cannot use that capability. Under `std.sync.Mutex` or an equivalent single-writer queue, stage a complete change plan and resulting index deltas. Validate current state, time, bound identities, expected revisions and uniqueness again after any work outside the lock. Two racing publications cannot both reserve a version. A signature racing a revocation counts according to commit order. Reject time rollback, checked arithmetic overflow or insufficient space before acknowledging. A no-op does not advance the sequence.

| Committed command | Atomic write set and derived actions |
|---|---|
| `publish` | optional package plus pending release, evaluate threshold immediately, include promotion when zero |
| `sign` | verified new signature plus any pending promotion, audit-only if already visible |
| `policy` | new policy and audit plus every required pending promotion in that org or package |
| `yank` | one event and terminal state, remove all public postings |
| `attach` | new slot and postings only if visible |

Maintain maps by all primary and unique keys, latest policy per scope, closed keys by scope, pending IDs by namespace/package, versions ordered by SemVer, and visible symbol postings by ASCII-folded name. For substring search scan matching indexed names and order hits per API. On read, join postings to the same generation's visible rows. Copy the bounded response or pin its immutable generation before releasing the lock. No rolled-back or unsynced state may reach a reader. Backpressure while a large policy update commits is preferable to partial promotion.

A SQL adapter would use one serializable transaction per command with a serialized sequence allocator and namespace-level conflict protection against phantoms. A read view maps to a consistent snapshot. Insert policy before its audit, use deferred FK validation at commit, and let the event trigger apply a yank. Apply the same domain evaluator and conformance fixtures across adapters.

## Canonical JSON

This restricted format applies to success and error bodies, structured columns, slot hashing, WAL and snapshot rows. It is separate from the [binary signing payload](ARCHITECTURE.md#identity-and-bytes-to-sign).

1. Emit strict UTF-8 without BOM, whitespace outside strings or trailing newline. Sort object members by ascending unsigned UTF-8 bytes of decoded names. Reject duplicate decoded keys. Preserve array order after explicit domain sorting. Do not normalize Unicode.
2. Write literal `null`, `true`, `false` and shortest unsigned decimal integers without signs or leading zeros. No floating point. IDs and times are quoted canonical decimals. Zero is permitted for an expected revision sentinel only among revision strings.
3. In strings escape quotation mark as `\"` and backslash as `\\`. Emit each U+0000 through U+001F as `\u00xx` with lowercase hex, including TAB and LF when permitted. Leave slash and all other Unicode scalars unescaped. Reject forbidden input controls and unpaired surrogates. For example a Markdown value of one letter A and LF encodes as `{"format":"markdown","markdown":"A\u000a"}`.
4. A durable row object has **exactly the SQL column names**, including nulls. Encode INTEGER IDs, times and revisions as Id strings. `prerelease` is a boolean. Other integers are JSON numbers. BLOBs use unpadded canonical base64url. Structured TEXT (`deps,targets,keys_json,revoked_json,policy_json,proofs_json,content`) embeds the decoded array or object, never double-quoted JSON. Other TEXT is a string. Apply API depth 16 to external bodies and depth 24 to durable envelopes. Re-encoding durable bytes must reproduce them exactly.

## WAL and recovery

### Preconditions

Use a private local volume with a single externally enforced writer, durable file sync, independent files and stable file names. No shared writable replicas. Provision `registry.wal` (empty), `head.a` and `head.b` (identical genesis records) before accepting work, with files and directory entries durably installed. Treat missing files on an existing store as corruption. Never auto-initialize on open. An explicit offline initializer can use `std.fs.OsFs.write_bytes_atomic` and `File.fsync`. Deployment must ensure durable initial directory creation before admission. Reject volumes that cannot meet this contract. Subsequent commits require no file creation or rename. Open regular files relative to the private `OsFs` root without append or truncate mode. Use `File.pread`, `File.pwrite` and `File.fsync`, looping for short reads/writes, treating zero progress as failure.

All binary integers below use unsigned big-endian representation, checked before conversion, addition or allocation. Sequence, time and offsets are capped at 2^63−1. Magic strings are exact eight ASCII bytes including the final digit. `H` denotes raw 32-byte SHA-256. Genesis has sequence, time and end offset 0 and a 32-byte all-zero tip. The version digit covers both serialization and deterministic replay semantics.

### One committed command per frame

```text
wal_frame = "KREGWAL1" || u64(sequence) || u64(time_us) || previous_tip[32]
            || u32(body_length) || body[body_length] || tip[32]
tip       = H(all preceding bytes of this frame, starting at magic)
head      = "KREGHED1" || u64(sequence) || u64(time_us) || u64(end_offset)
            || tip[32] || H(preceding 64 bytes of this head)
```

Frame overhead is 92 bytes. Heads are exactly 96 bytes. `end_offset` is exclusive from WAL byte zero. First frame uses sequence 1 and genesis previous tip. Each later frame increments sequence by one and links its predecessor's tip. Body is 1–4,194,304 bytes of canonical JSON. There are exactly five schemas. Each row placeholder below denotes the full durable row defined above.

```text
{"op":"publish","package":PackageRowOrNull,"release":PendingReleaseRow}
{"op":"sign","signature":SignatureRow}
{"audit":AuditRow,"op":"policy","policy":PolicyRow}
{"event":YankEventRow,"op":"yank"}
{"artifact":ArtifactRow,"op":"attach"}
```

A publish carries a package row iff newly created. Always encode the release before immediate evaluation. Command timestamps equal header time for created rows. During replay, derive expected policy predecessor from prior state, check input rows and deterministically execute the same v1 decisions at header time. No wall clock, randomness, network authentication, request throttling or API retries during replay. Verify stored signatures and artifact integrity. The frame records verified facts, never credentials. Policy-triggered promotions use the same deterministic evaluator in ascending release ID order. Derived updates need no unbounded frame even if an entire org is promoted. Freeze evaluator semantics for this log version. Migrate offline to change them.

### Commit protocol

1. With the writer serialized, fully validate and allocate the next state and frame. The two synced heads agree before a new command. Write at current committed end, preserving every committed byte. This may overwrite an abandoned suffix. Sync the WAL before touching either head.
2. Write the complete next head at offset zero of A, sync A, then write the identical head to B and sync B. Never begin the next commit with only a single repaired copy. A valid new head makes a transaction recoverable even if its client saw no response.
3. Publish planned state and indexes together, release serialization and acknowledge only after both syncs. Any uncertain positional write, sync, or post-sync application failure takes the process out of service until recovery. Never continue appending on an assumed failure. Reads must not progress from an uncertain generation.

### Optional snapshot

Checkpoint a consistent committed generation under writer exclusion. Encode rows in the following table order with tags 1–7 respectively: `packages`, `releases`, `signatures`, `whitelist_policies`, `whitelist_audit_log`, `yank_events`, `release_artifacts`. Within each, sort by ascending primary key, comparing integers numerically and binary/text keys as unsigned bytes. Omit empty tables. Each row is canonical JSON of 1–4,194,304 bytes.

```text
snapshot = "KREGSNP1" || head[96] || u64(row_count) || records || H(all preceding snapshot bytes)
record   = u8(table_tag) || u32(row_length) || row[row_length]
```

Write exactly `row_count` records, no padding or trailing data. Bound the complete file to 64 MiB for the in-memory atomic write. Skip the checkpoint if it would exceed the cap. Install using `OsFs.write_bytes_atomic` to `registry.snapshot`. A missing, stale or torn snapshot is expendable. Never truncate the committed log or advance either head for a checkpoint. The snapshot saves domain replay work. WAL history grows with writes and requires capacity monitoring and offline archival planning.

### Restart and failure matrix

- Read both fixed heads. An I/O error stops recovery. Validate length, magic, bounds and checksum. If both invalid, fail closed. If both valid, require identical records or A exactly one generation ahead of B. Otherwise stop. Choose the higher valid generation, or the sole valid record when the other is torn. Under this sync model an acknowledged command has two durable copies. Unexpected media loss or rollback of the entire volume requires external backups.
- Scan frames from offset zero through the selected end. Check boundaries, lengths, magic, sequence, monotone time, previous tip and digest, and match the selected head and any older valid head at their exact boundaries. Missing or corrupt **committed** bytes, unknown formats or divergent valid heads halt startup. Never downgrade to an older head to evade a failed WAL check. Ignore all suffix bytes beyond the selected end. No truncate primitive required.
- Use a snapshot only after checking its checksum, embedded head against a verified WAL boundary, counts, record ordering, schema, FKs, audit history, proof sets, artifact hashes and all state invariants. Otherwise replay from genesis. Replay remaining commands in order, rejecting impossible transitions. Rebuild indexes from validated rows. If the heads differ, rewrite and sync only the stale or torn copy before serving. Never rewrite the sole good copy during repair. If both already agree, no repair is needed.
- A crash before any new valid head leaves only an ignored suffix. A crash after A is valid can recover the new commit. After both syncs the commit must survive. Crash fixtures should interrupt every short write, sync, head repair, snapshot install and acknowledgment edge. Also test corruption within a committed frame, torn suffixes, wrong snapshot tips, version mismatch and state equivalence with full replay.
- Checksums detect accidental modification. Protect the volume and backups against hostile rewrites. No checksum scheme here establishes independent authenticity or protects against a malicious operator.
