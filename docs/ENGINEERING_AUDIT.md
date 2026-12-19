# SVR Tuition engineering audit

Reviewed the Next.js PWA, shared API and Flutter app from eb9fc7f. The separate Expo client was outside scope. This was a targeted implementation pass across both projects. It does not certify all screens, permissions or production behavior.

CodeGraph indexed 1,345 files and 229 routes across the monorepo. The available Graphify snapshot covered 20,806 nodes at ef9a3f53. I used its cache relationships for navigation and checked the current code directly. Supabase checks used the active project referenced by Flutter. The linked Vercel project was staging. No deployment, live migration, outbound mail or production load test was performed.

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

## Open work in priority order

1. Supabase reported [9 anonymous](https://supabase.com/docs/guides/database/database-linter?lint=0028_anon_security_definer_function_executable) and [63 authenticated](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable) execution grants on privileged functions, 7 mutable search paths and disabled [leaked-password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection). Findings can overlap. Verify intended callers and role tests in staging before restricting permissions. Four RLS tables had no policy. Confirm whether service-only access is intended.
2. Review 27 [RLS initialization findings](https://supabase.com/docs/guides/database/database-linter?lint=0003_auth_rls_initplan), 333 multiple-policy findings, 16 [duplicate index findings](https://supabase.com/docs/guides/database/database-linter?lint=0009_duplicate_index), 49 unindexed foreign keys and 105 unused indexes. The active profiles table estimated only 17 live rows, so scan counts alone are weak grounds for index changes. Check representative larger staging data first.
3. Cumulative database statement samples included update_daily_analytics averaging 338.14 ms over 78 calls, learning_student_insights at 93.27 ms over 159 and cron_try_lock at 42.93 ms over 592. These are database means, not API percentiles. Analytics refresh is user-triggered. Profile the functions in staging before altering their transaction behavior. Vercel showed no staging runtime errors in the preceding seven days. Production traffic and p95 remain unverified.
4. Three moderate development findings remain in the Critters CSS dependency chain. The forced npm fix proposes a breaking downgrade. Validate a replacement with CSS and rendering tests. Flutter reported 32 direct and 97 transitive outdated packages. Test plugin upgrades on Android and iOS separately. Pub outdated is a version check, not a security scan.
5. Exercise account switching, offline queue replay, push and Gmail delivery in staging. Test long-running sessions on a low-memory phone. The screen cache limits entries by count, not bytes. Large tutor rosters still produce long student filters, and offset pagination can drift under concurrent writes. The student scoring rules remain duplicated between Dart and TypeScript. Add shared reference fixtures before changing business logic.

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
