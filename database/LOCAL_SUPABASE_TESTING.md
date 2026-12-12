# Supabase replication and remediation

13 December 2026. Production remains on hold. No hosted environments were created and no production migrations or data writes were performed.

| Environment | Hosted cost | Limits and use |
| --- | --- | --- |
| Local CLI and Docker | $0 Supabase charges | Uses workstation resources. Supports synthetic Auth, Storage, PostgREST, Realtime and genuine PostgreSQL sessions. Hosted limits, SMTP, backup/PITR and production traffic require separate checks. |
| Separate Free project | $0 if an active Free slot is available | Two active projects across organizations you own or administer. Idle projects pause after one week. Shared CPU, 500 MB database, 1 GB files and 5 GB uncached egress. Requires explicit schema and settings setup, with synthetic data. Account slot availability was not verified. |
| Supabase staging branch | Micro compute from $0.01344/hour, approximately $0.32/day or $9.68 for 30 days | Eligibility, plan charges, egress and disk usage may add costs. Branches have separate services. Confirm a project-specific quote and retention window before creation. |

Sources: [Supabase pricing](https://supabase.com/pricing), [Free plan limits](https://supabase.com/docs/guides/platform/billing-on-supabase), [branch billing](https://supabase.com/docs/guides/platform/manage-your-usage/branching), [local CLI workflow](https://supabase.com/docs/guides/local-development/cli-workflows).

## Replication procedure and blocker

Docker Desktop initially had no Linux engine pipe. Starting it restored Engine 29.10.1. The pinned Supabase CLI 3.6.0 executed, initialized a separate temporary folder and started pulling service images. The production schema export dry run was rejected with HTTP 403 while initializing the CLI login role. Supabase MCP read access does not grant CLI export privileges. A project owner can provide a reviewed schema-only export or grant the intended export access through the normal project workflow.

Use a schema-only dump and include public application objects, custom Auth and Storage policies, extension requirements, grants and publications. Restore only into the separate local stack. Review managed-schema differences first. Seed disposable users and records and reconfigure integration credentials and callbacks for local services. Omit production rows, Auth accounts/passwords, file contents and secrets. The backend repository contains schema and migration source that can be used as a separate baseline after verifying its order and completeness. The live catalog is the authority for production parity. During local work keep commands scoped to the temporary folder and do not link the local fixture stack to production.

## Migration candidates and rollbacks

| Candidate | Verified basis | Rollback and release check |
| --- | --- | --- |
| fee_replay.sql | Retains RPC signature, scopes search path to catalog and temporary schema with explicit application references. In-memory regression covers retries, installments, screenshot evidence and invalid bundles. | fee_replay_rollback.sql restores the prior RPC and keeps receipts for reconciliation. Compare live function and grants immediately before deployment. Verify all payment writers and linked parent journeys. |
| trigger_permissions.sql | Catalog confirmed five trigger-only routines with direct or inherited client EXECUTE. Preserve service and owner privileges. Synthetic trigger writes continued after revoke. | trigger_permissions_rollback.sql restores the captured EXECUTE grants. Compare live owners, role ACLs and grant options before deploying either candidate. |
| validate_payment_month.sql | Existing payments_month_range allows NULL and rejects values outside 1–12. Read-only production aggregate found zero out-of-range records. Validation passed in a synthetic database. | validate_payment_month_rollback.sql restores NOT VALID while preserving enforcement for new writes. This requires a table lock. Recheck lock behavior in staging. |
| access_logs_rls_initplan.sql | Moves a row-independent identity lookup into a scalar subquery. Synthetic rows stayed identical before, after and after rollback. | access_logs_rls_initplan_rollback.sql restores the original expression. Measure the staging plan and latency with realistic volumes. |
| payment_duplicate_index.sql | Two identical nonunique B-tree student_id indexes. Both valid, default storage options, neither backs a constraint. | payment_duplicate_index_rollback.sql rebuilds the retired index concurrently. Run both scripts outside a transaction on a compatible migration runner. Compare full definitions and dependency metadata and confirm staging plan before dropping. |

Candidates are kept outside the CLI auto-apply directory pending parity and approval. The remaining advisor flags need caller-by-caller review. Replacing grants or search paths in bulk can disrupt valid RPCs and triggers. Apart from the confirmed duplicate pair, zero scans do not justify dropping indexes. Test expensive policy changes on realistic synthetic data before changing semantics. Live roles, storage, rate limits and actual business flows still need a compatible fixture schema and application credentials.

## Local test results

- Supabase PostgreSQL 17.12 in Docker passed eight simultaneous RPC requests across separate connections. Every request returned the same payment ID and exactly one payment and one receipt existed. The first fixture run exposed a cross-owner privilege error. The migration now explicitly assigns the receipt table to the same owner as the fee function. The corrected test passed in a fresh database.
- The same Docker fixture verified concurrent duplicate-index removal and recreation while retaining the equivalent index.
- PGlite passed fee edge cases and rollback, trigger grants and rollback, month validation and rollback, and access-log policy result equivalence.
- The container test database used synthetic tables and identity fixtures. It cannot verify hosted Auth sessions, storage integration, application callbacks, the reconciliation writers or workload latency.

For a repeat run, install pinned `pg@8.16.3` and `@electric-sql/pglite@0.6.3` into a disposable package directory and set `NODE_PATH` to its node_modules. Use a fresh loopback-only PostgreSQL 17 database named `svr_fee_fixture` with a fixture superuser and set `SVR_FIXTURE_DATABASE_URL` locally. Run `node database/fee_concurrency_test.cjs`, `node database/fee_replay_test.cjs` and `node database/hardening_test.cjs`. Never point the fixture script at the production database.
