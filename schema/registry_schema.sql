-- Registry v1 logical reference, SQLite 3.38+ with JSON and STRICT tables.
-- Apply to an empty database. Enable both pragmas on every connection.
-- Application checks, including cryptography and policy evaluation, are in SCHEMA.md.
PRAGMA foreign_keys = ON;
PRAGMA recursive_triggers = ON;
BEGIN;

-- Empty scope_name denotes the org. Each row is a complete immutable revision.
CREATE TABLE whitelist_policies (
    policy_id              INTEGER PRIMARY KEY CHECK (policy_id > 0),
    namespace              TEXT NOT NULL CHECK (length(namespace) BETWEEN 1 AND 39
                                AND namespace NOT GLOB '*[^a-z0-9-]*'
                                AND namespace NOT LIKE '-%' AND namespace NOT LIKE '%-'
                                AND instr(namespace, '--') = 0),
    owner_id               INTEGER NOT NULL CHECK (owner_id > 0),
    scope_name             TEXT NOT NULL CHECK (length(scope_name) <= 64
                                AND scope_name NOT GLOB '*[^a-z0-9-]*'
                                AND scope_name NOT LIKE '-%' AND scope_name NOT LIKE '%-'
                                AND instr(scope_name, '--') = 0),
    revision               INTEGER NOT NULL CHECK (revision > 0),
    previous_policy_id     INTEGER REFERENCES whitelist_policies(policy_id),
    release_min_signers    INTEGER NOT NULL CHECK (release_min_signers BETWEEN 0 AND 64),
    prerelease_min_signers INTEGER NOT NULL CHECK (prerelease_min_signers BETWEEN 0 AND 64),
    keys_json              TEXT NOT NULL CHECK (json_valid(keys_json)
                                AND json_type(keys_json) = 'array' AND json_array_length(keys_json) <= 64),
    changed_at             INTEGER NOT NULL CHECK (changed_at > 0),
    UNIQUE (namespace, scope_name, revision),
    UNIQUE (policy_id, namespace, owner_id),
    CHECK ((revision = 1) = (previous_policy_id IS NULL)),
    FOREIGN KEY (policy_id) REFERENCES whitelist_audit_log(policy_id) DEFERRABLE INITIALLY DEFERRED
) STRICT;

CREATE TABLE whitelist_audit_log (
    policy_id       INTEGER PRIMARY KEY REFERENCES whitelist_policies(policy_id),
    actor           TEXT NOT NULL CHECK (length(CAST(actor AS BLOB)) BETWEEN 1 AND 128),
    reason          TEXT NOT NULL CHECK (length(CAST(reason AS BLOB)) BETWEEN 1 AND 512),
    revoked_json    TEXT NOT NULL CHECK (json_valid(revoked_json)
                         AND json_type(revoked_json) = 'array' AND json_array_length(revoked_json) <= 64)
) STRICT;

CREATE TABLE packages (
    package_id      INTEGER PRIMARY KEY CHECK (package_id > 0),
    namespace       TEXT NOT NULL,
    name            TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 64
                         AND name NOT GLOB '*[^a-z0-9-]*' AND name NOT LIKE '-%'
                         AND name NOT LIKE '%-' AND instr(name, '--') = 0),
    first_spelling  TEXT NOT NULL CHECK (replace(first_spelling, '_', '-') = name),
    enrollment_id   INTEGER NOT NULL,
    owner_id        INTEGER NOT NULL,
    repository_id   INTEGER NOT NULL CHECK (repository_id > 0),
    repo            TEXT NOT NULL CHECK (length(repo) BETWEEN 3 AND 140
                         AND lower(substr(repo, 1, instr(repo, '/') - 1)) = namespace),
    created_at      INTEGER NOT NULL CHECK (created_at > 0),
    UNIQUE (namespace, name),
    UNIQUE (package_id, repository_id, repo),
    FOREIGN KEY (enrollment_id, namespace, owner_id)
        REFERENCES whitelist_policies(policy_id, namespace, owner_id)
) STRICT;

CREATE TABLE releases (
    release_id         INTEGER PRIMARY KEY CHECK (release_id > 0),
    package_id         INTEGER NOT NULL,
    version            TEXT NOT NULL CHECK (length(version) BETWEEN 1 AND 64),
    prerelease         INTEGER NOT NULL CHECK (prerelease IN (0,1)),
    repository_id      INTEGER NOT NULL,
    repo               TEXT NOT NULL,
    tag                TEXT NOT NULL CHECK (tag = version OR tag = 'v' || version),
    commit_sha         TEXT NOT NULL CHECK (length(commit_sha) = 40 AND commit_sha NOT GLOB '*[^0-9a-f]*'),
    github_release_id  INTEGER NOT NULL CHECK (github_release_id > 0),
    github_asset_id    INTEGER NOT NULL CHECK (github_asset_id > 0),
    asset_name         TEXT NOT NULL CHECK (length(asset_name) BETWEEN 8 AND 128
                            AND asset_name GLOB '[a-zA-Z0-9]*.tar.gz'
                            AND asset_name NOT GLOB '*[^a-zA-Z0-9_.-]*'),
    asset_url          TEXT NOT NULL CHECK (asset_url = 'https://github.com/' || repo
                            || '/releases/download/' || tag || '/' || asset_name),
    asset_sha256       TEXT NOT NULL CHECK (length(asset_sha256) = 64
                            AND asset_sha256 NOT GLOB '*[^0-9a-f]*'),
    asset_size         INTEGER NOT NULL CHECK (asset_size BETWEEN 1 AND 33554432),
    deps               TEXT NOT NULL CHECK (json_valid(deps) AND json_type(deps) = 'array'
                            AND json_array_length(deps) <= 128),
    kova_version       TEXT NOT NULL CHECK (length(kova_version) BETWEEN 1 AND 66),
    targets            TEXT NOT NULL CHECK (json_valid(targets) AND json_type(targets) = 'array'
                            AND json_array_length(targets) <= 32),
    license            TEXT NOT NULL CHECK (length(license) BETWEEN 1 AND 256),
    published_at       INTEGER NOT NULL CHECK (published_at > 0),
    state              TEXT NOT NULL CHECK (state IN ('pending','visible','yanked')),
    visible_at         INTEGER CHECK (visible_at >= published_at),
    policy_json        TEXT CHECK (policy_json IS NULL OR
                            (json_valid(policy_json) AND json_type(policy_json) = 'object')),
    proofs_json        TEXT CHECK (proofs_json IS NULL OR (json_valid(proofs_json)
                            AND json_type(proofs_json) = 'array' AND json_array_length(proofs_json) <= 64)),
    UNIQUE (package_id, version),
    FOREIGN KEY (package_id, repository_id, repo) REFERENCES packages(package_id, repository_id, repo),
    CHECK ((visible_at IS NULL) = (policy_json IS NULL) AND (visible_at IS NULL) = (proofs_json IS NULL)),
    CHECK (state = 'yanked' OR (state = 'pending') = (visible_at IS NULL))
) STRICT;

CREATE TABLE signatures (
    release_id      INTEGER NOT NULL REFERENCES releases(release_id),
    signer_pubkey   BLOB NOT NULL CHECK (length(signer_pubkey) = 32),
    signature       BLOB NOT NULL CHECK (length(signature) = 64),
    received_at     INTEGER NOT NULL CHECK (received_at > 0),
    PRIMARY KEY (release_id, signer_pubkey)
) STRICT, WITHOUT ROWID;

CREATE TABLE yank_events (
    release_id      INTEGER PRIMARY KEY REFERENCES releases(release_id),
    yanked_at       INTEGER NOT NULL CHECK (yanked_at > 0),
    actor           TEXT NOT NULL CHECK (length(CAST(actor AS BLOB)) BETWEEN 1 AND 128),
    reason          TEXT NOT NULL CHECK (length(CAST(reason AS BLOB)) BETWEEN 1 AND 512)
) STRICT;

CREATE TABLE release_artifacts (
    release_id      INTEGER NOT NULL REFERENCES releases(release_id),
    kind            TEXT NOT NULL CHECK (kind IN ('docs','ai_index')),
    sha256          TEXT NOT NULL CHECK (length(sha256) = 64 AND sha256 NOT GLOB '*[^0-9a-f]*'),
    size_bytes      INTEGER NOT NULL CHECK (size_bytes BETWEEN 1 AND
                         CASE kind WHEN 'docs' THEN 1048576 ELSE 2097152 END),
    content         TEXT NOT NULL CHECK (json_valid(content) AND json_type(content) = 'object'
                         AND length(CAST(content AS BLOB)) = size_bytes),
    uploaded_at     INTEGER NOT NULL CHECK (uploaded_at > 0),
    PRIMARY KEY (release_id, kind)
) STRICT, WITHOUT ROWID;

CREATE INDEX release_discovery ON releases(package_id, state, prerelease);
CREATE INDEX pending_by_package ON releases(package_id, release_id) WHERE state = 'pending';
CREATE INDEX repository_packages ON packages(repository_id);
CREATE INDEX yanks_by_time ON yank_events(yanked_at);

CREATE TRIGGER policy_chain BEFORE INSERT ON whitelist_policies
WHEN (NEW.scope_name <> '' AND NOT EXISTS (
        SELECT 1 FROM whitelist_policies WHERE namespace = NEW.namespace AND scope_name = ''
        AND revision = 1 AND owner_id = NEW.owner_id))
  OR (NEW.revision > 1 AND NOT EXISTS (
        SELECT 1 FROM whitelist_policies WHERE policy_id = NEW.previous_policy_id
        AND namespace = NEW.namespace AND scope_name = NEW.scope_name AND owner_id = NEW.owner_id
        AND revision = NEW.revision - 1 AND changed_at < NEW.changed_at))
BEGIN SELECT RAISE(ABORT, 'invalid policy chain'); END;

CREATE TRIGGER package_enrollment BEFORE INSERT ON packages
WHEN NOT EXISTS (SELECT 1 FROM whitelist_policies WHERE policy_id = NEW.enrollment_id
                 AND scope_name = '' AND revision = 1)
BEGIN SELECT RAISE(ABORT, 'invalid enrollment'); END;

CREATE TRIGGER release_initial BEFORE INSERT ON releases WHEN NEW.state <> 'pending'
BEGIN SELECT RAISE(ABORT, 'insert pending before evaluation'); END;

CREATE TRIGGER release_identity BEFORE UPDATE OF
    release_id, package_id, version, prerelease, repository_id, repo, tag, commit_sha,
    github_release_id, github_asset_id, asset_name, asset_url, asset_sha256, asset_size,
    deps, kova_version, targets, license, published_at ON releases
BEGIN SELECT RAISE(ABORT, 'immutable release'); END;

CREATE TRIGGER release_transition BEFORE UPDATE ON releases
WHEN NEW.release_id <> OLD.release_id OR NOT (
    (OLD.state = 'pending' AND NEW.state = 'visible')
    OR (OLD.state IN ('pending','visible') AND NEW.state = 'yanked'
        AND NEW.visible_at IS OLD.visible_at AND NEW.policy_json IS OLD.policy_json
        AND NEW.proofs_json IS OLD.proofs_json
        AND EXISTS (SELECT 1 FROM yank_events WHERE release_id = OLD.release_id)))
BEGIN SELECT RAISE(ABORT, 'illegal release transition'); END;

CREATE TRIGGER apply_yank AFTER INSERT ON yank_events
BEGIN
    SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM releases WHERE release_id = NEW.release_id
                AND state <> 'yanked' AND NEW.yanked_at > coalesce(visible_at, published_at))
                THEN RAISE(ABORT, 'invalid yank') END;
    UPDATE releases SET state = 'yanked' WHERE release_id = NEW.release_id;
END;

CREATE TRIGGER signature_open BEFORE INSERT ON signatures
WHEN NOT EXISTS (SELECT 1 FROM releases WHERE release_id = NEW.release_id
                 AND state <> 'yanked' AND published_at < NEW.received_at)
BEGIN SELECT RAISE(ABORT, 'signature slot closed'); END;

CREATE TRIGGER artifact_open BEFORE INSERT ON release_artifacts
WHEN NOT EXISTS (SELECT 1 FROM releases WHERE release_id = NEW.release_id
                 AND state <> 'yanked' AND published_at < NEW.uploaded_at)
BEGIN SELECT RAISE(ABORT, 'artifact slot closed'); END;

CREATE TRIGGER packages_fixed BEFORE UPDATE ON packages
BEGIN SELECT RAISE(ABORT, 'immutable package'); END;
CREATE TRIGGER signatures_fixed BEFORE UPDATE ON signatures
BEGIN SELECT RAISE(ABORT, 'immutable signature'); END;
CREATE TRIGGER policies_fixed BEFORE UPDATE ON whitelist_policies
BEGIN SELECT RAISE(ABORT, 'immutable policy'); END;
CREATE TRIGGER audit_fixed BEFORE UPDATE ON whitelist_audit_log
BEGIN SELECT RAISE(ABORT, 'immutable audit'); END;
CREATE TRIGGER yanks_fixed BEFORE UPDATE ON yank_events
BEGIN SELECT RAISE(ABORT, 'immutable yank'); END;
CREATE TRIGGER artifacts_fixed BEFORE UPDATE ON release_artifacts
BEGIN SELECT RAISE(ABORT, 'immutable artifact'); END;

CREATE TRIGGER packages_keep BEFORE DELETE ON packages
BEGIN SELECT RAISE(ABORT, 'package reserved'); END;
CREATE TRIGGER releases_keep BEFORE DELETE ON releases
BEGIN SELECT RAISE(ABORT, 'version reserved'); END;
CREATE TRIGGER signatures_keep BEFORE DELETE ON signatures
BEGIN SELECT RAISE(ABORT, 'signature retained'); END;
CREATE TRIGGER policies_keep BEFORE DELETE ON whitelist_policies
BEGIN SELECT RAISE(ABORT, 'policy retained'); END;
CREATE TRIGGER audit_keep BEFORE DELETE ON whitelist_audit_log
BEGIN SELECT RAISE(ABORT, 'audit retained'); END;
CREATE TRIGGER yanks_keep BEFORE DELETE ON yank_events
BEGIN SELECT RAISE(ABORT, 'yank retained'); END;
CREATE TRIGGER artifacts_keep BEFORE DELETE ON release_artifacts
BEGIN SELECT RAISE(ABORT, 'artifact retained'); END;
COMMIT;
