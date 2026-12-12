# Production schema parity and deployment plan

13 December 2026. Status **HOLD**. The local Supabase stack is operational and the repository baseline runs, but production schema parity is unverified.

## HTTP 403 diagnosis

- Supabase CLI 3.6.0 is installed through npx and Docker is healthy.
- The CLI default profile authenticated successfully enough to list projects. Its project list did not contain SVR Tuition ref `vgdlqzytxbgphqfkqfyl`. The Codex Supabase plugin previously read that same project's catalog using a separately authorized connection.
- The failing explicit-project dump dry run returned `DbConfigLoginRoleStatusError` with HTTP 403 during login role initialization. It did not reach Postgres, so the observed failure is not a DNS, PostgreSQL password or pooler error. The ref was explicit. The current Flutter checkout has no linked CLI project. A link cannot grant project access.
- Attempting an isolated named CLI profile without an existing profile file returned `ProfileLoadError`. The default profile and saved credentials were preserved. No authorized direct database password or connection string was supplied. DNS shows a direct IPv6 record. If the owner is on IPv4, choose the session pooler connection from Dashboard Connect.
- No production schema dump, user rows, auth credentials, file contents or secrets were obtained.

## Owner handoff

1. Sign into Supabase CLI with the organization identity that can access the SVR Tuition project. On the workstation run `npx --yes supabase@3.6.0 login`, then `npx --yes supabase@3.6.0 projects list`. Confirm the exact ref above is listed. Use the Dashboard's organization access controls to confirm the identity or approved token can use the [CLI dump endpoint](https://supabase.com/docs/reference/cli/supabase-db-remote). The temporary CLI login-role path can require database write capability even for a schema-only dump. If that capability is not appropriate, ask an existing authorized database owner to supply the export instead. [Connection options](https://supabase.com/docs/guides/database/connecting-to-postgres).
2. In a private folder outside Git run `npx --yes supabase@3.6.0 db dump --remote=vgdlqzytxbgphqfkqfyl --schema public --file svr-public-schema.sql`. This is schema-only by default. If role initialization still returns 403, use the owner-approved direct or session-mode PostgreSQL connection copied from Dashboard Connect. With PostgreSQL 17 client tools, set PGHOST, PGPORT, PGUSER, PGDATABASE and PGSSLMODE from that connection, then use `pg_dump --password --schema-only --schema=public --file=svr-public-schema.sql`. Enter the database password at its prompt. Keep credentials out of chat, URLs in shell history and repository files.
3. Export Auth and Storage definitions for **review**, for example `pg_dump --password --schema-only --schema=auth --schema=storage --file=svr-managed-schema-review.sql`. Do not restore the managed schemas wholesale over local Supabase. Extract project-owned Auth hooks, triggers, grants and Storage policies after comparing the local managed defaults. Capture custom schema types and extensions required by the application. Preserve ACLs and ownership information.
4. Capture publication settings and table membership separately from `pg_publication` and `pg_publication_tables`. Capture bucket settings as reviewed configuration only. Do not export auth.users, storage.objects, Vault values, cron command bodies or any data rows. Review function bodies and default expressions for embedded secrets before providing the files.
5. Provide the reviewed export paths locally. Restore into a fresh isolated stack and compare normalized table and column definitions, constraint validation, indexes, triggers, RPC signatures and definitions, grants, RLS flags and policy expressions, publication coverage and custom managed-schema policies. Compare PostgreSQL and extension versions. Seed synthetic data only after checking parity.

## Local execution evidence

The Docker CLI stack started and reached healthy Auth, Storage, Realtime and PostgreSQL services. Imported backend commit d392bd8's base schema into the empty local database. The initial parity migration failed because the base lacked test_papers.student_id. It passed after importing the test paper and assigned homework prerequisites. Imported repository Storage migrations, API rate limits, fee automation and tutor fee entry. The initial fee HTTP smoke failed because proof_url was missing. Applying tutor fee entry and reapplying the scoped proof policy resolved the local prerequisite. The local fee replay candidate applied. This is a selected repository baseline and remains substantially smaller than production's 100 public tables.

`node database/local_supabase_smoke.cjs` passed against loopback. It created five disposable .test accounts. The successful run verified:
- Password sign-in for each role, own profile visibility for a student, linked student visibility for a parent, attendance for an assigned tutor, and profiles for an admin.
- Upload of a synthetic private fee proof by the student and retrieval by the linked parent using source policies and a local bucket fixture.
- Four simultaneous student and parent requests through PostgREST returning the same fee ID, and six parallel service-side rate-limit increments returning 1–6.
- Issuing and redeeming a local recovery token, and direct Auth admin deletion cascading to the profile. This does not run the Next.js deletion handler or verify email delivery.

The independent PostgreSQL and PGlite results and rollback scripts are in [local verification](LOCAL_SUPABASE_TESTING.md). The baseline does not contain all production objects addressed by the other candidates. Do not add placeholder production objects to claim parity. End-to-end Next.js reconciliation, device sign-in against local Supabase, production Auth/Storage policies, load baselines, backups and judicial or statutory retention behavior remain open. Existing Flutter checks are historical.

## Ordered production rollout after approval

1. Freeze the approved schema revision and capture recoverable baseline definitions and grants. Verify a staging restore. Establish representative query timings and lock observation with synthetic data.
2. Apply trigger grant and access-log RLS candidates separately. Check normal trigger writes and role behavior after each. Roll back with the corresponding scripts in reverse order if callers or plans regress.
3. Validate the existing month constraint after a fresh zero-invalid aggregate and lock review. Roll back with the separate NOT VALID script only if required.
4. Apply fee replay with the app contract unchanged. Test concurrent requests, usual family, tutor and admin actions, legitimate installments, ambiguous retries and reconciliation before rollout. Use the saved RPC rollback and retain journal rows for reconciliation if needed.
5. Remove the confirmed duplicate index concurrently in its own deployment step after checking the surviving index. Recreate concurrently if required.
6. Monitor errors, duplicate pending counts and payment reconciliation. Escalate stale ledger entries and roll back the relevant migration rather than replacing live data from the old snapshot.
