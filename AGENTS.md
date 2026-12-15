<!-- BEGIN KOVA-ORG-GOVERNANCE v1 -->
## Org Governance & Contribution Contract
- **License**: Outbound `Apache-2.0 OR MIT` (inbound `Apache-2.0 AND MIT`); brand assets excluded (`TRADEMARK.md`).
- **IP Hygiene**: Never copy confidential, proprietary, or incompatible copyleft (GPL/AGPL/LGPL/MPL) code; identify permissive third-party material before merge.
- **Accountability & Provenance**: Every PR requires an accountable human submitter/reviewer before merge. Never emit `Signed-off-by:` for any `[bot]` or model; record agent tooling via `Co-authored-by: <agent>[bot] <...>` or `Assisted-by: <tool>`.
- **Canonical Policy**: https://github.com/kova-pl/.github (`GOVERNANCE.md`, `AI_POLICY.md`, `CONTRIBUTING.md`, `TRADEMARK.md`).
<!-- END KOVA-ORG-GOVERNANCE v1 -->

## Registry workflow

- Step 1 freezes the design. Wait for independent review and convergence before Step 2 introduces annotated interfaces. Keep implementation out of the design checkpoint.
- Treat the architecture, HTTP contract and logical schema as one contract. Review changes to signing bytes, identity, visibility, durable formats and cache keys together. Version incompatible formats. Keep the logical SQL and store invariants aligned.
- Target pure Kova 0.5.0 with public annotations only. Use `kova-query <symbol> --json` for stdlib lookups from the matching compiler checkout. Batch multi-file reads. Keep network, clock and storage effects out of domain decisions.
- Never retain package archives, expose pending records on reads, trust caller-supplied identity or bypass the single transaction that updates policy, audit and visibility. Verify signatures over the canonical bytes. Keep credentials and untrusted content out of logs.
- Plan small independent checkpoints. Commit each completed task with Conventional Commits, stage only relevant paths and preserve unrelated changes. For Codex include `Co-authored-by: Codex[bot] <codex@openai.com>`. Do not push without authorization.
- Run builds and tests synchronously with a 240–300 second timeout. Redirect both streams to a temporary log and inspect only the last 80 lines on failure. Avoid polling loops. For unavoidable long waits use at least 30000 ms.
- When Nowledge Mem MCP is available, search with `filter_labels: "proj:registry"` before architecture, planning, recurring infrastructure debugging or policy changes. Upsert durable decisions, procedures, lessons and preferences under that label. Exclude secrets and transient run state.
