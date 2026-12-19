# SVR Tuition engineering audit

Reviewed the Next.js PWA, shared API and Flutter app from eb9fc7f. The separate Expo client was outside scope. This was a targeted implementation pass across both projects. It does not certify all screens, permissions or production behavior.

CodeGraph indexed 1,345 files and 229 routes across the monorepo. The available Graphify snapshot covered 20,806 nodes at ef9a3f53. I used its cache relationships for navigation and checked the current code directly. Supabase checks used the active project referenced by Flutter. The linked Vercel project was staging. That first pass did not deploy changes. The subsequent production results below supersede its open findings.

## Production follow-up

The official Vercel production domain served the revised worker (v9). The homepage, login page and offline page returned 200. The unauthenticated push status request returned 401. The unread endpoint returned private, no-store headers. The last five-minute runtime error check was clear. This short observation does not establish sustained reliability.

Production deployment started at d5034ef. Revision 50352b8 also contains the Flutter changes. The final local PWA build and 526 tests passed with SVR_BENCH enabled, including concurrent subscription renewal and transient failure coverage. The browser tries one fresh device registration on an ownership conflict. Flutter avoids an account-wide push removal when the local device has no saved token. Server-side push status now fetches one row plus a count.

Five migrations were applied to the production Supabase database. Rollbacks are under docs/rollback and must be reviewed against current schema drift. For full reversal use signed_access, minimal_grants, policy_plans, indexes, then access_analytics. Rollback restores earlier permissions and should only be used to address a confirmed regression.

| Supabase finding | Before | After |
| --- | ---: | ---: |
| Per-row authentication checks | 27 | 0 |
| Multiple permissive policies | 333 | 0 |
| Mutable function search paths | 7 | 0 |
| Duplicate indexes | 16 | 0 |
| Unindexed foreign keys | 49 | 0 |
| Anonymous privileged functions | 9 | 3 |
| Authenticated privileged functions | 63 | 58 |
| Indexes without recorded scans | 105 | 152 |

The first RLS pass compared visible primary keys for all 17 profiles across 54 tables inside the migration. The second checked 56 tables and required sign-in for the formerly public exams read. Fingerprints matched for signed-in reads. The available roles were administrator, tutor and student. No parent profile was available. A separate anonymous check returned zero exam rows. All 102 public tables retain RLS. Four server-only tables intentionally have no client policy or client grants. The two API roles have no remaining table-level TRUNCATE, TRIGGER, REFERENCES or MAINTAIN grants. The default change covers tables created by postgres.

The analytics query now aggregates people and batches once each and uses timestamp ranges. Old and new daily values matched. A rolled-back administrator refresh took about 51 ms and a repeat after the last policy change took about 55 ms. The earlier 338 ms historical statement mean is not a matched benchmark. A signed-in push insert, repeat upsert, read and delete passed with a synthetic endpoint inside a rolled-back transaction. No notification or email was sent.

Android production 4.0.0+24 built as an AAB and APK. Both signatures verified with matching signing certificates. The JAR verifier identified a self-signed certificate without timestamp. Play's registered upload key has not been independently compared. Use a normal release build with the prod flavor so Flutter regenerates the release plugin registrant. All 1,089 Flutter tests and changed-file analysis passed.

### Remaining production work

- Play distribution, iOS signing and physical device testing remain unverified. No emulator or ADB device was available. Flutter warns about plugin migration to built-in Kotlin, the Kotlin version and an unavailable Cupertino icon font.
- Supabase is on Free. Leaked-password protection needs Pro or higher. The three remaining anonymous privileged functions implement certificate verification, referral validation and public rankings. Preserve their documented clients and review authenticated RPCs individually before revoking grants.
- The unused index count increased after 52 additions and 16 duplicate removals. Reassess under real workload including parent deletes. Do not remove indexes solely because a scan counter is zero.
- Historical Sheets permission errors need the production service account and spreadsheet owner's ACL review. The historical payment deletion constraint is already absent in production. Test real delivery and payment lifecycle with dedicated accounts. No live financial records were edited.
- The npm production audit is clean. Three moderate development findings remain in the CSS toolchain. Native SDK upgrades and role-specific load tests are still outstanding.

## Evidence

| Check | Before | After |
| --- | --- | --- |
| PWA Vitest | 513 passed | 524 passed including the optional benchmark |
| Flutter | 1,087 passed | 1,089 passed |
| npm production audit | 18 findings including 2 critical and 8 high | 0 |
| Roster scoring median | 229.23 ms | 19.61 ms |
| Plain cacheable navigation | 2 writes | 1 write |
| Submission chunks for 601 assignments | 4 serial reads | 4 reads in 2 waves, peak 3 |

The benchmark ran the original and revised TypeScript scorer sequentially with the same updated dependencies and one Vitest worker. Each run used one warmup and 11 timed samples with 2,000 students sharing a batch, 120 assignments and 84,000 attendance rows. Serialized results had identical SHA-256 digests. This is a favorable synthetic case for batch reuse. It excludes database, network and rendering time. An earlier run with different dependencies and machine load measured 378 and 43 ms. No Flutter frame-time or production latency improvement is inferred.

The Next.js production build passed type checking and generated 162 static pages. ESLint on the changed TypeScript files and Flutter analysis reported no issues. Chrome with a local test server verified one network request across two immutable bundle reads, offline replay of cacheable HTML and offline fallback for private HTML. A local Nodemailer stream transport generated a MIME attachment without connecting to Gmail.

## Changes

- The worker routes API requests before matching file extensions, skips bearer and common token URLs, honors private storage directives and isolates Cache Storage failures from network delivery. Browser writes run under waitUntil. Version 9 invalidates old worker caches. Pages marked private, no-store or no-cache now fall back to the offline page when disconnected. Cacheable routes must be revisited to repopulate storage.
- Flutter orders file mutations by key, waits for previous writes during account changes and prevents old in-flight requests from supplying or evicting results for the next session. The screen hook rechecks lifecycle and request identity after disk waits. Both new race tests failed before these changes.
- Both risk loaders use stable ID ordering for ranged reads, break timestamp ties and limit concurrent submission queries. The scorer sorts shared homework once per class and retains only the newest mark per student in its lookup. Multi-class and individual assignments still use a merged ordering.
- The lockfile updates Next.js from 16.2.6 to 16.5.3 and refreshes affected dependencies. Nodemailer 10.6.8 supplies its own types. Vitest 5.1.2 requires a supported Node release such as 22.12+ on the Node 22 line. Local checks used Node 24.20.0. Keep the updated lockfile with the manifest.

## Database advisor references

- [Role and function permissions](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable)
- [RLS plan optimization](https://supabase.com/docs/guides/database/database-linter?lint=0003_auth_rls_initplan)
- [Duplicate indexes](https://supabase.com/docs/guides/database/database-linter?lint=0009_duplicate_index)
- [Password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection)

## Repeat locally

From SVR-TUITION in PowerShell run the following commands.

```powershell
npm ci
npm audit --omit=dev
npm test
$env:SVR_BENCH = '1'
npm test -- src/lib/roster-bench.test.ts --reporter=verbose --silent=false --maxWorkers=1
Remove-Item Env:SVR_BENCH
npm run build
```

From SVR Flutter run the following commands with dependencies installed.

```powershell
flutter analyze --no-pub
flutter test --no-pub -r expanded
dart pub outdated
```
