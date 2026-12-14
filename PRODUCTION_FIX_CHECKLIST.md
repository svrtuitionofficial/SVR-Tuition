# SVR Tuition — Production Fix Checklist

Companion to [PRODUCTION_READINESS_AUDIT.md](PRODUCTION_READINESS_AUDIT.md). Do not mark an item complete from code review alone; attach the named evidence.

## 12 December remediation update

See [issue register](PRODUCTION_REMEDIATION_REPORT.md), [test evidence](REGRESSION_TEST_REPORT.md) and [owner actions](MANUAL_RELEASE_CHECKLIST.md). Parent changes exist in backend source. Payment SQL is staged locally only. Signing, configuration, account cleanup and disclosure changes need release validation. All acceptance gates below remain open.

## Phase 1 — Mandatory release blockers

- [ ] **PR-003: Fail closed on release signing.** Remove the debug-signing fallback from release builds. **Effort:** 0.5–1 day. **Depends on:** upload key and Play Console access. **Accept when:** release build fails if signing config/key is missing; the release artifact certificate SHA-256 matches the Play upload certificate.
- [ ] **PR-010: Verify the exact Play artifact.** **Effort:** 0.5–1 day. **Depends on:** candidate AAB and Android bundle tooling. **Accept when:** AAB manifest confirms package `com.svrtuition.app`, correct version/version code and target API 36+; Play Console accepts the signed artifact and reports supported devices as intended.
- [ ] **PR-001 / PR-008: Verify and correct live RLS/backend authorization.** **Effort:** 1–3 days. **Depends on:** staging DB, base schema/migrations and API source. **Accept when:** parent can read only linked children; parents can access intended calendar/payment rows; unauthorized parent/student/tutor/admin requests fail at the server/database layer. Test positive and negative cases.
- [ ] **PR-002 / PR-009: Make fee submission concurrent-safe and idempotent.** **Effort:** 1–3 days. **Depends on:** installment semantics and migration review. **Accept when:** synchronized duplicate requests and retry-after-timeout create a stable single submission; legitimate split/multi-month payments still work; reconciliation has no duplicate pending rows.
- [ ] **PR-006: Prove account deletion end to end.** **Effort:** 1–5 days. **Depends on:** API route, storage/service inventory and public web deletion page. **Accept when:** disposable accounts for each supported role are removed from all associated stores; any lawful retention is documented; signed-in and external deletion flows complete; Play Console deletion URL is populated.
- [ ] **PR-007: Reconcile privacy and Data Safety disclosures.** **Effort:** 1–3 days plus legal review. **Depends on:** SDK/backend data inventory and Play Console. **Accept when:** app text, public policy and Play declarations match actual collection, sharing, purpose, retention and deletion; unsupported compliance/security wording is removed or substantiated.

## Phase 2 — High-priority stability and security

- [ ] **PR-004: Protect/minimize local sensitive data.** **Effort:** 2–5 days. **Accept when:** token and sensitive cache threat model is documented; sensitive data is minimized/encrypted as required; sign-out/account-switch/deletion cleanup covers preferences, disk cache and offline queue; tests pass on device.
- [ ] **PR-005: Validate release environment.** **Effort:** 0.5–1 day. **Accept when:** release packaging fails for missing Supabase values or disallowed origins; debug/test/prod projects cannot be confused; no secret value is logged or committed.
- [ ] **PR-008: Review backend controls and recovery.** **Effort:** 3–7 days. **Accept when:** route validation, role checks, rate limits, file access, service-role boundaries, secrets rotation, backup/restore and rollback are reviewed with staging evidence.
- [ ] Verify push, OAuth, password recovery, background sync and upload behavior using non-production accounts and service credentials. **Effort:** 2–4 days. **Accept when:** denied permissions, expired sessions, network loss and provider downtime produce recoverable UI states.

## Phase 3 — Performance, maintainability and UX

- [ ] Run the existing device integration/performance test on low-end and current Android devices. **Effort:** 2–4 days. **Accept when:** startup, scrolling, memory, battery and ANR/frame metrics are recorded with release-mode builds and no release-blocking regression remains.
- [ ] Complete TalkBack, contrast, touch-target and text-scaling review for critical login, payment, homework, attendance and parent flows. **Effort:** 2–5 days. **Accept when:** critical actions can be found and completed without sight and at large text scale; exceptions are documented.
- [ ] Add staging API/database contract coverage for parent, student, tutor, admin, payment, offline replay and deletion. **Effort:** 3–7 days. **Accept when:** each flow includes success, forbidden access, malformed input, timeout/retry and stale-session cases.
- [ ] Add reproducible CI release gates if no external pipeline exists. **Effort:** 1–3 days. **Accept when:** clean checkout runs analyzer/tests, validates release config and emits a traceable signed artifact; rollback instructions are exercised.
- [ ] Consider data/service boundaries around payments, linked-child access and account deletion where they reduce authorization drift. Avoid a full rewrite. **Effort:** iterative. **Accept when:** contracts are easier to test and no behavior regresses.

## Phase 4 — Optional post-launch enhancements

- [ ] Improve offline conflict visibility and recovery after Phase 1 and Phase 2 gates pass.
- [ ] Expand automated Android device/API coverage and repeat profiling after meaningful feature growth.
- [ ] Review dependency upgrades on their own compatibility/security merits; the Flutter tool reported 114 newer versions outside current constraints, which is not itself a reason to upgrade.

## Release sign-off evidence

- [ ] Signed AAB hash, package/version, target API and upload certificate recorded.
- [ ] Staging authorization/RLS test report attached, including negative cases.
- [ ] Payment race/replay and reconciliation evidence attached.
- [ ] Account deletion test evidence and public deletion URL verified.
- [ ] Privacy policy, Data Safety, audience/content rating and reviewer access reviewed in Play Console.
- [ ] Real-device release-mode smoke test and Play pre-launch report reviewed.
- [ ] Backup/restore and rollback owners/instructions confirmed.

