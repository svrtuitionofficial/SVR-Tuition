# SVR Tuition Supabase production audit

13 December 2026, Asia/Kolkata. Decision **HOLD**. Evidence comes from read-only Supabase management and SQL queries, repository inspection and a synthetic regression. Advisor results identify review candidates. They do not establish an exploitable condition or a measured performance regression.

## Architecture and coverage

| Area | Verified evidence | Remaining verification |
| --- | --- | --- |
| Database | PostgreSQL 17 in ap-south-1, reporting healthy. Public schema contains 100 tables, six views, 386 indexes and 113 functions. Catalog shows 100 primary keys, 183 foreign keys, 31 unique constraints and 212 checks. Migration history contains 58 entries. | Compare production definitions against source by feature and replay migration history from a clean staging database. Catalog counts alone cannot establish normalization or domain correctness. |
| Application paths | Flutter and Next.js use Supabase Auth and PostgREST. Linked parents resolve child profiles and enrollment through deployed policies. Mobile fee confirmation uses the existing RPC signature. Administration and reconciliation also use separate backend routes. | Verify all four signed-in roles with known expected fixtures, including expired sessions, revoked links, uploads, retry and account removal. |
| Storage and deletion | Six buckets, one public. Catalog shows no per-bucket file size or MIME restrictions. Storage object RLS is enabled. The public deletion page previously returned HTTP 200. Backend deletion has separate profile and Auth steps. | Review public bucket contents by classification, inventory upload validations at each entry point, and test storage cleanup, retention and interrupted deletion with fixtures. |
| Realtime and jobs | Twelve tables in the publication covering attendance, batches, chat timers, exams, homework submissions, live classes, marks, messages, notifications, payments, profiles and test papers. Two enabled pg_cron jobs. No deployed Edge Functions or staging branches listed. | Verify role-specific event delivery, reconnect behavior, job history and external scheduler/notification integrations. |
| Resource and operations | 27 MB database. Activity snapshot showed 21 idle, two active and eight internal backends against a server setting of 60 connections. Cumulative counters showed one deadlock and about 457 GB of temporary file writes. The statistics reset timestamp was unavailable. Logs returned activity for Postgres, the API gateway, Auth, Realtime, pooling, PostgREST and Storage in the default 24-hour window. | Measure peak traffic, pool headroom, slow queries, costs and alert coverage over a representative window. Cumulative temp writes and a single connection snapshot do not establish current pressure. Backup/PITR entitlement, recovery point, restore time and an actual restore remain unverified. |

## Findings and remediation

| Priority | Finding and evidence | Disposition |
| --- | --- | --- |
| High | Production payment submission still uses the original RPC body. The replay journal is absent. Neither deployed fee RPC contains the proposed advisory lock or uses the journal. Aggregate check found zero overlapping pending fee periods at the time sampled. | Improved the local migration to reject repeated periods in a single bundle and normalize numeric fields before fingerprinting. It preserves separate subsequent installment requests and the public RPC signature. Apply only after staging confirms concurrency, reconciliation and compatibility with the other payment writers. |
| High | One payment check constraint is unvalidated. Catalog evidence cannot show whether existing rows satisfy it. | Review the exact invariant and historical data under financial-data approval. Validate in staging before deciding how to handle any historical exceptions. |
| High review | Advisor flagged eight anonymous and 62 authenticated SECURITY DEFINER exposures and seven functions with mutable search paths. The public schema has 90 SECURITY DEFINER functions and only three of its six views use invoker semantics. | Review intended public endpoints, trigger-only routines and internal functions separately. Map caller contracts and view grants before proposing permission changes. The aggregate findings do not establish unauthorized data access. |
| Medium | RLS is enabled on all 100 public tables and 10 storage tables. There are 236 policies across public, storage and Auth. The advisor found three RLS-enabled resources with no policies, 27 initialization-plan findings and 283 findings for multiple permissive policies. | Policies for linked parents exist. Validate role semantics in staging before consolidating policies or changing grants. Three no-policy findings may represent intentional service-only tables. |
| Medium | Leaked-password protection is disabled according to the advisor. The designated email matches one confirmed Auth user. The database has a rate-limit relation. | Confirm the Auth plan and settings, and test rate limits using a staging account. No account session was opened and no credentials or identifiers were retrieved. |
| Medium | Performance advisor shows 16 duplicate-index findings, 48 unindexed foreign keys and 120 unused-index findings. The raw public catalog reports 175 zero-scan indexes and no invalid indexes. | Catalog and advisor use different criteria. Keep indexes that back constraints and rare or seasonal workloads. Use representative staging query plans and data sizes to prioritize changes. No indexes were removed. |

## Executed tests

- Management queries succeeded for project metadata, migration history, advisor results, branches, Edge Functions and aggregate logs. SQL queries read catalogs and aggregate counts. No production rows were created, updated or deleted.
- `node database/fee_replay_test.cjs` passed using in-memory PGlite and synthetic records. Covered reordered bundles, numeric formatting, replay after settlement, subsequent installment, screenshot retry, rollback on invalid month and duplicate period rejection. The final ledger count assertion also passed.
- `git diff --check` reported no whitespace errors and emitted line ending notices for two existing changed Dart files.
- Prior Flutter evidence remains recorded in [the regression report](REGRESSION_TEST_REPORT.md). The 1,064 tests and Android smoke test were from earlier runs, before this SQL-only change.

## Release gates

An existing isolated staging project or approval for a quoted branch is needed. Production lists no branch and the local Docker daemon was unavailable. Verify the designated account and disposable role users on staging through ordinary application flows. Exercise parallel payment sessions and all writers, proof storage, installments, retry after ambiguous commits, reconciliation and account cleanup. Confirm backup and restore, review the advisor findings with legitimate callers, then approve any production migration and permission changes separately. Preserve payment data, the prior RPC definitions and grants for rollback. No production change or GitHub push was made.

References: [Supabase database advisor](https://supabase.com/docs/guides/database/database-linter), [backup and recovery](https://supabase.com/docs/guides/platform/backups), [Supabase changelog](https://supabase.com/changelog).
