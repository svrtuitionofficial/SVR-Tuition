# SVR Tuition Flutter — Production Readiness Audit

**Audit date:** 2026-12-12  
**Repository:** `SVR-Flutter-` (`main`, clean working tree at audit start/end)  
**Application:** Flutter 4.0.0 (build 24), Android package `com.svrtuition.app`  
**Decision:** **NOT READY for an unrestricted production release; CONDITIONAL evaluation only after backend and release evidence is supplied.**

## Scope and method

This review inventories the Flutter repository, reads platform/build/configuration files and the bundled v4 Supabase SQL, follows representative authentication, parent, payment, API, offline-cache and privacy flows, reviews the existing workflow/performance audit documents, and executes the Flutter static analyzer and all package tests. The repository contains 24,806 files including generated output, 454 Dart files, 68 test files, and 10 role/feature screen directories. The application spans admin, AI, auth, engagement, learning, ops, parent, shared, student and tutor areas.

This workspace does **not** contain the Next.js backend source, the base database schema/migration history, CI workflow definitions, production Supabase state, Vercel configuration, Play Console listing/declarations, or test accounts. Therefore API authorization, deployed schema/RLS, remote deletion behavior, production monitoring, actual API target level in the uploaded artifact, Play declarations and live user flows cannot be conclusively certified from this repository. Existing `docs/WORKFLOW_AUDIT.md` explicitly records backend findings as waiting for application. That document is useful evidence of unresolved work, but its claims about a remote database are not independently re-tested here.

No source, configuration, database or architecture files were changed. The only new files are this report and the requested remediation checklist. No production endpoint was called. Secrets were not printed. The ignored local environment files exist; no sensitive configuration filename found in the app repo was tracked by Git.

## A. Executive summary

| Dimension | Score / 100 | Basis |
|---|---:|---|
| Overall production readiness | **34** | Core business flows depend on unverified backend state; one server-side duplicate-write race is visible; release signing can silently use the debug key; operational readiness is not evidenced. |
| Google Play readiness | **40** | Android configuration is present, but the signed submission artifact, target API level, privacy/Data Safety forms, account-deletion web resource, reviewer access and console state are unverified. |
| Functional completeness | **56** | Broad role/feature implementation and extensive unit/layout tests exist; parents and some payment behavior are contingent on policies/services outside the submitted code. No real-device or live integration run was done. |
| Architecture and maintainability | **68** | Clear core/auth/models/hooks/screens/components split, shared API wrapper and error/offline abstractions; 454 Dart files and direct Supabase access from screens create a large, tightly coupled feature surface. |
| Security | **48** | TLS-only app transport, role-aware routing, server RPC checks and Android backup disabled are positive. Plain local caches, live RLS/backend gaps, credential/build provenance and external service controls remain unresolved. |
| Performance | **72** | Device-aware budgets, list/cache practices and extensive layout/performance-oriented tests are present. No low-end device benchmark, startup/frame measurement, battery profiling or production traffic measurement was available. |
| UI/UX and accessibility | **72** | Reusable design system, responsive layout tests and some semantics are present. Automated widget/layout tests do not establish screen-reader, contrast, touch target, font scaling on device or all navigation quality. |
| Testing and reliability | **74** | Analyzer clean and 1,062 tests passed. Tests are chiefly unit/widget/layout; no live API/RLS, release build/signing verification, device matrix, migration test or failure-injection run in this audit. |
| Infrastructure and operations | **25** | Monitoring hooks exist, but backend deployment/CI/backup/alerting/rollback/SLO and secret rotation cannot be reviewed from this checkout. |

**Scoring method:** scores reflect evidence available in this checkout. Verified code and executed local checks earn credit; unverified controls do not. Each category is weighted by release impact, and a hard release gate cannot be averaged away by a strong score elsewhere. **Overall confidence: moderate for the Flutter repository, low for the end-to-end production system.**

**Final verdict: NOT READY** until release signing/artifact identity and live backend schema/RLS/payment/deletion behavior are proven; after those gates, re-evaluate. A clean build or test suite alone cannot close the evidence gaps.

## B. Issue register

Effort is a rough engineering estimate. “Requires Manual Verification” means the repository evidence exposes a material unknown that must be closed in the actual deployed service or console.

### PR-001 — Parent data access and calendar are blocked on deployed RLS

- **Severity / category:** P1 — Backend authorization / essential functionality
- **Location:** `lib/screens/parent/hooks/use_linked_students.dart:13-18`; `lib/screens/parent/calendar_screen.dart:54-68`; `docs/WORKFLOW_AUDIT.md`, “Blockers — the app cannot work until these land” (B1/B3)
- **Affected flow:** Parent linked-child loading and family calendar.
- **Evidence/root cause:** The client first reads `parent_student`, then reads linked rows from `profiles`; the calendar then requires `enrollments`, `exams`, `homework` and `test_papers`. The checked-in `RUN_IN_SUPABASE_v4.0.sql` adds features and policies for its new tables but does not define the base `profiles` / calendar table policies. The repository’s own audit says parent profile visibility and calendar access policies were still pending. The actual live policies are outside this checkout.
- **Impact/reproduction:** With the documented policy state, sign in as a parent linked to a child; the child profile query returns no rows, and the parent tabs/calendar appear empty. This is essential functionality for the parent role.
- **Recommended fix:** Before release, inspect the live schema and `pg_policies`; apply least-privilege parent policies for linked children and calendar data, then test as a parent against both allowed and unrelated student IDs. Do not infer access from UI checks.
- **Effort / regression risk:** 1–3 days backend plus role regression; high data-isolation regression risk.
- **Verification:** Integration tests with two parents/two unrelated students; verify read boundaries for each table and both positive and negative cases.
- **Status / confidence:** **Requires Manual Verification**, high confidence that repository alone does not prove deployed authorization; remote defect status must be confirmed.

### PR-002 — Concurrent fee submissions can create duplicate pending rows

- **Severity / category:** P1 — Data integrity / payments
- **Location:** `RUN_IN_SUPABASE_v4.0.sql:462-509`, especially `477-483`
- **Affected function:** `public.submit_fee_payment`
- **Evidence/root cause:** The RPC selects the latest pending payment for student/month/year, then inserts if none exists. The SQL comment explicitly states there is no `(student, month, year)` unique key and describes this as select-then-write. Two simultaneous requests can both observe no pending row and insert separate rows. There is no request idempotency key in the RPC parameters.
- **Impact/reproduction:** Submit the same first-time fee period from two signed-in sessions/devices at nearly the same time (or replay requests); separate pending ledger rows may be created, confusing reconciliation and fee status.
- **Recommended fix:** Add a database-enforced uniqueness/idempotency strategy that preserves legitimate installments (for example a unique request/reference key plus transactional upsert semantics). Test simultaneous duplicate requests and legitimate partial payments.
- **Effort / regression risk:** 1–3 days; medium-to-high migration risk because historical duplicate rows and installment behavior need reconciliation.
- **Verification:** Concurrent integration test with synchronized calls; assert exactly one pending row for the same submission key and valid separate installment rows when inputs differ.
- **Status / confidence:** **Confirmed**, high confidence in race window from SQL flow; production occurrence not measured.

### PR-003 — Release build silently falls back to debug signing

- **Severity / category:** P1 — Android release / supply chain
- **Location:** `android/app/build.gradle.kts:38-55`, especially `53-54`
- **Affected configuration:** `release` signing configuration.
- **Evidence/root cause:** If `android/key.properties` is absent, release uses `signingConfigs.getByName("debug")`. A release build can therefore complete while producing an artifact that is not signed with the registered Play upload key. README documents the same behavior (`README.md`, Build section). The checked-in build configuration does not fail closed.
- **Impact:** Upload rejection, inability to update an existing Play app, or release of an artifact with an unintended signing identity. The current AAB/APK were not cryptographically matched to Play Console’s upload certificate in this audit.
- **Recommended fix:** Make release builds fail when signing properties/key are missing; verify the artifact certificate SHA-256 against Play Console and record the artifact hash/provenance before upload.
- **Effort / regression risk:** 0.5–1 day; low code risk, release pipeline setup required.
- **Verification:** Build release with key absent and ensure it fails; build with the upload key and compare certificate fingerprint and package/version metadata with Play Console.
- **Status / confidence:** **Confirmed** configuration risk; current artifact acceptance is **Requires Manual Verification**.

### PR-004 — Local academic/financial caches are stored as ordinary app files/preferences

- **Severity / category:** P2 — Privacy / data at rest
- **Location:** `lib/core/storage.dart:3-37`; `lib/core/disk_cache.dart:10-36`; `lib/core/supabase.dart:24-30`
- **Affected data:** Offline screen payloads, cached profiles/preferences and persisted Supabase session (as described by the code comments).
- **Evidence/root cause:** Cache JSON is written as plain text through `SharedPreferences` and files in application support storage; no encryption layer or secure-storage package appears in `pubspec.yaml`. Android `allowBackup=false` limits one extraction path but does not encrypt application data on a compromised/rooted device or protect an unlocked device.
- **Impact:** A device compromise, forensic extraction or accidental debug/local backup exposure can reveal student academic and payment data and possibly session material. This is a bounded at-rest risk due to Android app sandboxing, not evidence of a remote exploit.
- **Recommended fix:** Classify cached fields; minimize sensitive cache payloads and retention; use platform-protected storage for secrets/tokens and consider encryption for sensitive offline records. Verify sign-out/deletion removes all cache and queue artifacts.
- **Effort / regression risk:** 2–5 days depending on offline requirements; medium risk to offline performance and migration behavior.
- **Verification:** Inspect app storage on a test device, validate encryption/retention, sign-out cleanup, process-death recovery and account-switch isolation.
- **Status / confidence:** **Confirmed** plain cache implementation; exploitability depends on device state.

### PR-005 — Production endpoint and Supabase configuration can silently use placeholder values

- **Severity / category:** P2 — Configuration / reliability
- **Location:** `lib/core/env.dart:1-14`; `lib/core/supabase.dart:26-30`; `README.md`, Configuration/Build sections
- **Affected flows:** Startup, login, Supabase and API calls.
- **Evidence/root cause:** Empty `SUPABASE_URL` / anon key are replaced with `https://placeholder.supabase.co` and `placeholder`; the API URL has a production default. The app can initialize instead of rejecting an incomplete release environment. This makes configuration mistakes appear as runtime network/auth failures.
- **Impact:** Misconfigured artifact shipped with nonfunctional auth/data; harder diagnosis; accidental use of production API with placeholder Supabase settings.
- **Recommended fix:** Add release-time validation that required values are present and that release host/project identifiers are explicitly allow-listed. Keep a deliberate non-production configuration for debug builds.
- **Effort / regression risk:** 0.5–1 day; low.
- **Verification:** Build with each required variable omitted and assert release packaging fails; confirm debug and production settings select intended origins.
- **Status / confidence:** **Confirmed**, high confidence.

### PR-006 — Account deletion outcome depends on unavailable server behavior and external Play resource

- **Severity / category:** P1 — Privacy / Play policy
- **Location:** `lib/auth/auth_provider.dart:412-420`; `lib/screens/auth/delete_account_screen.dart:77-80,126-135`; `lib/screens/auth/privacy_screen.dart:29-35`
- **Affected flow:** Account/data deletion; external portal `${Env.apiUrl}/delete-account`.
- **Evidence/root cause:** The client calls `/api/account/delete`, signs out on a successful response and displays that personal records were permanently deleted. The actual route and downstream deletion/retention implementation are not in this repository. A signed-in privacy-page link opens a separate web deletion portal. Neither endpoint’s availability nor deletion of associated backend/storage/third-party records was verified.
- **Impact:** A success message could be shown despite incomplete deletion; Play policy requires a clear in-app and external deletion path and deletion of associated user data, subject to disclosed retention.
- **Recommended fix:** Verify deployed endpoint authentication, role-specific deletion, storage/analytics/third-party cleanup, retry/status tracking and lawful retention. Test the public external request URL and ensure it is entered in Play Console.
- **Effort / regression risk:** 1–5 days depending on backend; high data-retention regression risk.
- **Verification:** End-to-end deletion on disposable accounts for each role; query every relevant store after completion; verify external URL without sign-in and Play Console form.
- **Status / confidence:** **Requires Manual Verification**, high confidence that client alone cannot prove completion.

### PR-007 — Privacy claims and current data disclosures need a legal/implementation reconciliation

- **Severity / category:** P2 — Privacy / Play Data Safety
- **Location:** `lib/screens/auth/privacy_screen.dart:16,53-65,71-88`
- **Affected area:** In-app privacy notice and Play listing declarations.
- **Evidence/root cause:** The notice is dated August 10, 2026; labels itself “Official Legal Document” and says “Compliant with DPDPA 2023 & Google Play Families Policy.” Its scope text describes web/PWA/TWA, while this is a native Flutter app using Supabase, Firebase Messaging, Sentry and device/file integrations. It asserts end-to-end protection, while the described protection is RLS and encryption in transit; that wording does not establish end-to-end encryption. Actual SDK data flows and the Play Data Safety form were unavailable.
- **Impact:** Inaccurate disclosures can create privacy-law exposure and Play rejection/enforcement, particularly for an app handling children’s academic and payment information.
- **Recommended fix:** Reconcile each collection/share/retention statement with current code, SDK behavior, backend logs, legal entity and store declaration; remove unsupported compliance/security assertions; verify policy URL is public and current.
- **Effort / regression risk:** 1–3 days plus legal review; low technical regression risk.
- **Verification:** SDK/data-flow inventory, policy review, Play Data Safety cross-check and policy URL test.
- **Status / confidence:** **Requires Manual Verification**; mismatch in the app text is confirmed, legal non-compliance is not asserted.

### PR-008 — End-to-end backend authorization, deletion and operational controls are outside this checkout

- **Severity / category:** P1 — Security / backend / operations
- **Location:** `lib/core/api.dart:24-35`; `lib/core/supabase.dart:24-37`; `docs/WORKFLOW_AUDIT.md` (backend findings sections); backend source not supplied
- **Affected areas:** All API-backed features and roles.
- **Evidence/root cause:** The app sends Supabase bearer tokens to external Next.js routes and makes direct Supabase table/RPC calls. Actual route handlers, service-role use, server validation, rate limiting, CORS/redirect behavior, schema/migrations, backups and deployed secrets are not present here. Existing workflow notes list parent access, payment, tutor scope and other database policy findings as pending backend application.
- **Impact:** UI role checks cannot substitute for backend authorization. Cross-user access, broken writes, service outages or recovery failures cannot be excluded from Flutter code alone.
- **Recommended fix:** Gate release on an independent review of current deployed routes and `pg_policies`, negative authorization tests, migration state, backups/restores, monitoring/alerting, rollback and key rotation.
- **Effort / regression risk:** 3–7 days for verification and fixes; scope-dependent.
- **Verification:** Staging API/security tests, role matrix, restore drill and production configuration review.
- **Status / confidence:** **Requires Manual Verification**, high confidence as a scope gap.

### PR-009 — Fee submission has no database idempotency key for retries/replays

- **Severity / category:** P2 — Backend reliability / financial integrity
- **Location:** `RUN_IN_SUPABASE_v4.0.sql:409-417,443-461,477-509`; client call `lib/components/payments/payment_confirmation_modal.dart:376-408`
- **Affected function:** `submit_fee_payment` and multi-month UPI submissions.
- **Evidence/root cause:** Server validates month, amount and UTR and restricts caller to self/linked child, which are positive controls. However request arguments have no stable submission ID; duplicate detection checks only previously **paid** rows with the same UTR, not repeated pending submissions. The client correctly handles partial legacy fallback failures, but retries/replays are not made idempotent at the database boundary.
- **Impact:** Repeated valid submissions can update/create unexpected pending rows; with concurrent first submissions this combines with PR-002. Manual reconciliation workload and incorrect fee history are possible.
- **Recommended fix:** Introduce durable idempotency and explicit installment semantics; do not use UTR alone as a uniqueness key because screenshot-only submissions are allowed.
- **Effort / regression risk:** 1–3 days; medium migration risk.
- **Verification:** Replay identical request after timeout and assert stable result; test screenshot-only, split payments and multiple months.
- **Status / confidence:** **Confirmed** lack of idempotency field in supplied RPC; practical impact depends on client/request patterns.

### PR-010 — Target API level and submitted bundle identity are not pinned or verified here

- **Severity / category:** P1 — Google Play technical release gate
- **Location:** `android/app/build.gradle.kts:19-33`; `pubspec.yaml:1-4`; existing artifacts under `build/app/outputs/{bundle,flutter-apk}/release`
- **Affected area:** Android submission.
- **Evidence/root cause:** `compileSdk`, `targetSdk`, version code and version name are delegated to the installed Flutter toolchain rather than pinned in this project file. Existing local AAB/APK artifacts exist, but their target SDK, upload certificate, application ID/version metadata and Play Console correspondence were not inspected/verified in this audit. Current official Google Play requirements state that from August 31, 2026, new apps and updates must target Android 16/API 36 or higher.
- **Impact:** A stale artifact or mismatched toolchain can be rejected or fail on current Android behaviors even if the source configuration appears valid.
- **Recommended fix:** Inspect the exact candidate AAB with bundle/APK tooling, record metadata and hash, and verify target API 36+, package, version code, upload certificate and Play App Signing state in Console.
- **Effort / regression risk:** 0.5–1 day; medium platform behavior risk when changing SDK.
- **Verification:** `bundletool dump manifest`/Play pre-launch report and Play Console upload validation.
- **Status / confidence:** **Requires Manual Verification**. The policy requirement itself is verified against [Google Play target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878?hl=en).

### PR-011 — No repository evidence of CI release gates or infrastructure recovery drills

- **Severity / category:** P2 — DevOps / operational readiness
- **Location:** Repository inventory; no `.github/workflows`, `bitbucket-pipelines.yml`, or equivalent CI definitions were found under `SVR-Flutter-`.
- **Affected area:** Reproducible releases, static checks, signing, staged rollout, monitoring and recovery.
- **Evidence/root cause:** The checkout contains local build products and a manual deploy checklist, but no app CI definition or documented verified rollback/restore drill. Backend operations may exist outside this repo and were unavailable.
- **Impact:** Release steps can depend on local machine state; signing/configuration mistakes and regressions may reach users without repeatable gates.
- **Recommended fix:** Add or identify controlled CI for analyze/test/release build/signing provenance and document staged rollout/rollback. Verify external backend monitoring and backups separately.
- **Effort / regression risk:** 1–3 days; low.
- **Verification:** Rebuild from clean checkout in CI; demonstrate rollback and restore procedures in staging.
- **Status / confidence:** **Requires Manual Verification** for organization-wide systems; no app CI file in this checkout is confirmed.

## C. Feature completeness matrix

“Functional” here describes code paths in the repository, not successful operation against live services.

| Feature | Implementation Status | Functional Status | Test Status | Issues | Production Readiness |
|---|---|---|---|---|---|
| Authentication, OAuth and password reset | Implemented; Supabase PKCE + deep links | Partially functional; provider config/redirects are external | Auth mount tests; no live sign-in | PR-005, PR-008, PR-010 | Unverified |
| Account/profile | Implemented | Partially functional; account role and service behavior require backend | Layout/logic tests only | PR-001, PR-006, PR-008 | Unverified |
| Parent linked students/calendar | Implemented | At risk/possibly blocked by documented RLS gaps | Layout only; no deployed-policy test | PR-001 | Not ready until proven |
| Student learning, homework, attendance, results | Implemented across screens | Partially verified | Logic and layout tests; no live CRUD/network failure testing | PR-008 | Unverified |
| Tutor batch, marks, homework, materials, chat | Implemented across screens | Partially verified; server-side batch scoping not available | Logic/layout tests | PR-008 | Unverified |
| UPI fee submission and receipts | Implemented; SQL `submit_fee_payment` exists | Partially functional; payment orchestration and actual reconciliation not verified | Math/receipt/UI tests; no concurrent DB test | PR-002, PR-009 | Not ready until idempotency and live flow proven |
| Admin finance/payroll/reconciliation | Implemented | Partially verified; database policies/triggers are external | Logic and layout tests | PR-008 | Unverified |
| AI generation/grading/feedback | Implemented with external API dependency | Configuration-dependent; model/API failures and spend controls unverified | Logic tests only | PR-008 | Unverified |
| Chat/realtime/push | Implemented; Firebase/Expo bridge documented | Partially functional; credentials, subscriptions, background delivery untested | UI/logic tests | PR-008 | Unverified |
| Offline reads/write queue | Implemented | Partially functional; conflict/replay against current server not tested | Unit tests, no interruption/device test | PR-004, PR-009 | Conditional |
| Notifications/background jobs/widget | Implemented; Android-specific pieces | Partially functional; OS permission/background behavior untested on devices | Some tests; integration perf test not run | PR-008, PR-010 | Unverified |
| Account deletion/privacy | Client path implemented | Requires remote deletion + public web resource verification | No end-to-end deletion test | PR-006, PR-007 | Not ready until proven |
| Analytics/monitoring/crash reporting | Client hooks present | Configuration and end-to-end delivery unverified | Not tested against Sentry/production | PR-008, PR-011 | Unverified |

## D. Architecture assessment

The Flutter code has a recognizable layered-by-folder structure: `core/` for API/environment/storage/Supabase, `auth/` for session/roles, `models/`, hooks, shared UI/components, navigation/shell and role-oriented screen folders. Riverpod, hooks and GoRouter are used; there is a shared API client with timeouts/retry behavior, an offline cache/queue, error reporting and device performance budgeting. This is a meaningful base for continued maintenance.

The implementation is not a strict repository/service architecture. Numerous screens and feature modules call Supabase directly, so data access, authorization assumptions and presentation logic are spread across a large surface. The 454-file Dart footprint makes cross-cutting policy changes difficult to reason about; tests are broad in layout/logic but do not establish service contracts with a fake/staging backend. The local code audit document describes the app and backend as parity-coupled, but the backend source is absent here, so contract drift cannot be independently checked.

No rewrite is justified. Favor targeted improvements: establish typed service/repository boundaries around the highest-risk domains (payments, parent-linked data, account deletion), centralize role-aware query/write contracts, add staging integration tests, and keep lower-risk presentation modules as-is. The highest architecture limitation is not raw scale; it is the difficulty of proving authorization and transactional behavior across direct client queries and external APIs.

## E. Testing and verification results

| Command/action | Result |
|---|---|
| `flutter --version` | Flutter 3.47.6 stable; Dart 3.13.5 available in environment. |
| `flutter analyze` | **Passed:** `No issues found!` (ran in 157.0 seconds). |
| `flutter test` | **Passed:** all **1,062 tests** passed (about 52 seconds). PDF tests emitted expected font fallback warnings for built-in Helvetica Unicode support; no test failed. |
| `flutter build appbundle --release --dart-define-from-file=env.json --build-dir=<temporary path>` | **Not run:** Flutter 3.47.6 rejected `--build-dir` as an unsupported option before starting a build. `flutter build appbundle --help` confirmed no output-directory override, so the existing release artifact was not overwritten. This is not a build failure. |
| Repository inventory / `git status` | 24,806 files recursively including generated files; 454 Dart files; 68 test files; clean working tree. |
| Dependency resolution during Flutter commands | Succeeded; tool reports 114 packages have newer versions incompatible with current constraints. This is inventory evidence only; no blind upgrades or vulnerability conclusions were made. |
| Live API, Supabase RLS, deletion, payment integration | Not run; no production service was contacted and no safe staging credentials/environment was supplied. |
| Android release build / artifact verification | Not run. Existing AAB/APK files were present but their signing identity/manifest were not verified. The configuration permits debug-key fallback. |
| Device/emulator, accessibility, performance profiling | Not run. Existing widget tests exercise many 320dp/1.6x, tablet and landscape layouts, but do not replace real devices or screen-reader checks. |
| Dependency vulnerability scan / license scan | Not run; no scanner was available/selected in this pass. Package availability output is not a vulnerability report. |
| CI, deployed infra, backup/restore | Not verifiable from the Flutter checkout. |

No tests were added. The existing integration test `integration_test/notifications_scroll_perf_test.dart` was not run because it requires a device/emulator and performance harness.

## F. Prioritised remediation roadmap

### Phase 1 — Mandatory release blockers

1. **Fail closed on missing release signing key; prove candidate AAB certificate and metadata** (PR-003, PR-010). **Effort:** 0.5–1 day. **Dependency:** access to upload key and Play Console. **Acceptance:** missing key makes release build fail; exact artifact has expected package/version, API 36+, and upload certificate accepted by Console.
2. **Verify live database policies and apply missing parent policy fixes** (PR-001, PR-008). **Effort:** 1–3 days. **Dependency:** staging database/schema plus backend owner. **Acceptance:** parent can see linked child data; cannot enumerate unrelated profiles/records; calendar and payments show intended rows.
3. **Make payment submission idempotent and concurrency-safe** (PR-002, PR-009). **Effort:** 1–3 days. **Dependency:** migration plan for existing duplicate rows/installment semantics. **Acceptance:** concurrent/replayed submissions have stable outcome; valid partial payments remain representable; bank reconciliation remains correct.
4. **Prove account deletion end to end and verify external deletion resource** (PR-006). **Effort:** 1–5 days. **Dependency:** backend route, storage inventory, public web resource and Play Console. **Acceptance:** disposable account of each supported role is deleted across associated stores; documented lawful retention is honored; external request path is reachable.
5. **Reconcile privacy notice, SDK flows and Data Safety form** (PR-007). **Effort:** 1–3 days plus legal review. **Acceptance:** no unsupported security/compliance claims; app disclosures, public policy, SDK behavior and Play declarations agree.

### Phase 2 — High-priority stability and security

1. Reduce and protect sensitive offline cache/session material (PR-004). **Effort:** 2–5 days. **Acceptance:** sensitive fields and token storage meet documented threat model; retention/sign-out/account-switch tests pass.
2. Add release configuration validation and environment allow-listing (PR-005). **Effort:** 0.5–1 day. **Acceptance:** a release cannot be built with missing Supabase config or unintended host/project.
3. Review backend route validation, privilege boundaries, rate limits, key rotation and file access (PR-008). **Effort:** 3–7 days. **Acceptance:** staging role/negative tests and abuse cases pass; no frontend-only authorization assumptions.

### Phase 3 — Performance, maintainability and user experience

1. Add staging contract/integration tests for representative student, tutor, parent, admin, payments, offline replay and deletion flows. **Effort:** 3–7 days. **Acceptance:** each feature row above has at least one successful path, denied path and network/error path.
2. Profile startup, scrolling, memory, battery and bundle/install size on low-end Android and current Android devices. **Effort:** 2–4 days. **Acceptance:** recorded baselines and no release-blocking ANR/frame/memory findings.
3. Audit all screens with TalkBack, large text, contrast and touch-target checks. **Effort:** 2–5 days. **Acceptance:** critical role flows are usable with screen reader and scaled text; documented exceptions fixed or accepted.
4. Introduce boundaries only around domains where they materially improve authorization/data correctness; no full rewrite. **Effort:** iterative.

### Phase 4 — Optional post-launch enhancements

- Consider broader automated device matrices, richer offline conflict UI and further cache tuning after release gates and telemetry are in place. Do not treat optional enhancements as a substitute for Phase 1 controls.

## G. Google Play release checklist

Current policy check used official Google Play documentation retrieved during the audit. The current target policy says new apps and updates must target Android 16/API 36 or higher from **August 31, 2026**. Account-creation apps need both in-app deletion initiation and an external web deletion resource, with associated data deletion; every app needs a public privacy policy and accurate Data Safety declaration.

| Requirement | Status | Evidence / action |
|---|---|---|
| Package name/version configured | PASS (source) | `com.svrtuition.app`, `4.0.0+24` configured; verify candidate artifact metadata. |
| Target API 36+ for new/update submission | UNVERIFIED | Gradle inherits Flutter toolchain `targetSdkVersion`; inspect exact AAB. [Official target API policy](https://support.google.com/googleplay/android-developer/answer/11926878?hl=en). |
| AAB artifact and Play App Signing | UNVERIFIED | AAB exists locally; no Console upload/signing state inspected. |
| Release upload key and artifact signature | FAIL as a release process gate | Gradle silently falls back to debug signing if key properties are absent. Verify supplied artifact and make build fail closed. |
| Min SDK/device compatibility and native ABI | UNVERIFIED | Values inherited from toolchain; run bundle/device compatibility report. |
| Android permissions justified | UNVERIFIED | Manifest requests camera, notifications, boot, biometric, network; media permissions removed. Review merged release manifest and actual user-visible need. |
| Exported components/deep links | UNVERIFIED | Main and OAuth callback activities exported; custom scheme and HTTPS callback configured. Validate app-link association and malicious-link behavior on device. |
| Cleartext traffic disabled | PASS (source) | Manifest sets `usesCleartextTraffic=false`; verify merged manifest and all SDK network endpoints. |
| Privacy policy present in app | PASS (UI exists) / UNVERIFIED (accuracy/public URL) | In-app page exists; legal/security and native data-flow claims need reconciliation. [Google Play user data policy](https://support.google.com/googleplay/android-developer/answer/10144311). |
| Public non-geofenced privacy policy URL in Console | UNVERIFIED | No Console access. |
| Data Safety form matches app and all SDKs | UNVERIFIED | No Play Console form or SDK disclosure inventory. |
| In-app account deletion | PASS (client path) / UNVERIFIED (server effect) | Client UI/API route exists; server deletion not in checkout. |
| External account deletion web resource | UNVERIFIED | App opens `/delete-account`; public availability and Console URL not verified. [Account deletion requirements](https://support.google.com/googleplay/android-developer/answer/13327111). |
| Data deletion question set completed | UNVERIFIED | Requires Play Console access. |
| Children/Families policy and target audience | UNVERIFIED | Student/child use is explicit; target audience, disclosures, ads and Families declarations need Console/legal review. |
| Content rating | UNVERIFIED | Requires current questionnaire in Console. |
| Reviewer app access/demo credentials | UNVERIFIED | No reviewer instructions/account supplied. Play policy asks developers to provide resources needed for review. [Developer Program Policy](https://support.google.com/googleplay/android-developer/answer/18977446). |
| Ads / billing / subscriptions declarations | NOT APPLICABLE based on inspected app code | No ad SDK, Play Billing or subscription implementation identified; UPI tuition fee payment is visible. Reassess if monetization changes. |
| AI third-party data disclosures and safeguards | UNVERIFIED | AI screens exist; backend/model data handling and current policy disclosures unavailable. Google clarified third-party AI integrations remain subject to User Data policy. |
| UGC moderation/reporting | UNVERIFIED | Chat/doubt/messaging features exist; policy applicability and moderation/reporting backend not available. |
| Testing track and Android Vitals | UNVERIFIED | No Play Console testing/quality data. |
| App access, store listing and screenshots accurately describe current app | UNVERIFIED | Console listing not supplied. |
| Release testing across supported Android versions | FAIL (evidence absent) | Deploy checklist explicitly says no real phone testing; this audit did not run devices. |

## H. Audit coverage and limitations

**Inspected:** repository status and inventory; README, conventions-related audit/performance/deploy docs; pubspec/lock and analysis configuration; Android app Gradle, manifests and wrapper metadata; iOS metadata/privacy manifest; environment key names without values; app startup/core environment/API/Supabase/storage/cache; auth/deletion/privacy flows; payment client and v4 payment RPC; parent linked-child/calendar queries; test inventory; SQL function/policy coverage relevant to those paths; existing release outputs by presence and size only.

**Module coverage plan/status:**

| Area | Coverage | Remaining work |
|---|---|---|
| Auth, profile, privacy, deletion | Representative code paths traced | Live OAuth providers, email reset, account deletion and external portal |
| Parent | Child lookup/calendar query trace | Live RLS and complete parent journeys |
| Payment | Fee submission client/RPC trace | Concurrent DB test, actual UPI apps, bank reconciliation, service route |
| Student/tutor/admin/AI/ops/learning/shared screens | File inventory + existing workflow audit and test inventory; representative screen paths | Not every interactive widget was manually exercised; live CRUD/API coverage missing |
| Android/iOS platform config | Key manifests/build/privacy metadata read | Exact merged manifest, artifact signing, device/OS matrix; iOS release outside scope of Play decision |
| SQL | v4 supplied SQL searched/read for relevant RPC and policy footprint | Base schema, migration history and deployed state missing |
| Dependencies | Pubspec and tool resolution reviewed | CVE/license/maintenance scan not performed |
| Infrastructure | App endpoints/config wiring reviewed | Backend/CI/Vercel/cloud state, SLOs, backup restore and costs unavailable |

**Not inspected or verified:** backend source repository and deployment; actual Play Console; production data/policies; external provider dashboards and quotas; real-device manual flows; signed candidate AAB certificate/manifest; pen test; API fuzzing/abuse; backup restore; complete accessibility and low-end performance profiling. No destructive tests or production writes were performed. Any claims about remote behavior remain explicitly unverified.

## I. Final production release decision

1. **Is the application genuinely production-ready?** No; end-to-end authorization, operational readiness and key release properties are not proven, with a concrete fee-write race visible.
2. **Is it safe to release to real users?** Not for unrestricted use yet. Gate on backend/RLS, payment idempotency, deletion and release signing verification.
3. **Is it ready for Google Play submission?** Not proven and currently **do not submit** until target API/artifact certificate, privacy/Data Safety, deletion URL, Families/content declarations and reviewer access are confirmed.
4. **Mandatory fixes before release:** fail-closed signing; verify exact API36+ artifact; close parent RLS and other backend authorization findings; fix payment concurrency/idempotency; prove account deletion and external resource; reconcile policy/Data Safety claims.
5. **What can wait?** Further architecture layering, broader performance polish and optional offline UX improvements can follow once release gates and telemetry are in place.
6. **Incomplete or broken features:** Parent linked-child/calendar behavior is documented as backend-policy blocked and is unverified in deployment; payment submission/reconciliation concurrency is unsafe under simultaneous first requests; server-backed account deletion and nearly all API CRUD outcomes were not verifiable from this checkout. No claim is made that all screens are broken.
7. **Five largest production risks:** (a) backend authorization/RLS drift, especially parent data; (b) duplicate pending payment rows under races/replays; (c) debug-key fallback and unknown candidate artifact signature; (d) account deletion/privacy declaration mismatch; (e) unencrypted sensitive local caches and unverified offline replay behavior.
8. **Additional manual testing required:** role-based integration tests with unrelated accounts; payment replay/concurrency and UPI/reconciliation tests; account deletion across stores; offline/timeout/session-expiry/process-death flows; Android API/version/device matrix including low-end hardware; screen reader and font scale; Play pre-launch report and Console declaration review.
9. **Would I approve this release as engineering lead?** **No**, not with the evidence currently available. I would reconsider after Phase 1 acceptance criteria are met and independently documented.

