# Regression evidence · 12 December 2026

## 13 December live Supabase verification

Project `vgdlqzytxbgphqfkqfyl` responded through the connected Supabase plugin and reported `ACTIVE_HEALTHY`. Read-only catalog queries confirmed the `mobile_parity_fixes` migration and parent read policies on profiles, enrollments, homework and test papers. RLS is enabled on each of the ten checked public application tables and on `storage.objects`. These checks confirm deployment metadata. Signed-in family, tutor and student journeys still need test accounts.

The production fee RPC body matches the checked-in pre-remediation body. Both fee RPCs are deployed. Neither uses the proposed transaction lock or replay journal, and the journal table is absent. The aggregate query found zero student/month/year groups with multiple pending rows at check time. It returned no payment rows or student identifiers. The isolated PGlite regression passed again for reordered bundle retries, settled retries, installments, screenshot retries and rollback after an invalid month.

The project catalog confirms the local legacy anon key exactly matches the enabled key. Health and Auth settings remain reachable. A 401 from the REST root also occurs with the catalog key, so the earlier root result alone does not warrant replacing the key. An authenticated application session is still needed to verify actual Data API requests.

The project lists no Supabase branches. No live accounts, payments, RLS policies or migrations were modified. The previous phone smoke test remains the most recent Android execution. Release and GitHub push remain pending staging transaction tests and approval for the production migration.

## Live and USB follow-up

The release APK built successfully with `flutter build apk --release --dart-define-from-file=env.json` in 76.1 seconds of Gradle time. The package is `com.svrtuition.app`, version `4.0.0+24`, with minimum API 24 and target API 36. The signer matched the installed APK before `adb install -r` succeeded. A cold launch on Samsung SM-S731B, API 37, showed rendered SVR Tuition UI. Android reported 373 ms to draw and no fatal AndroidRuntime entry for the app process during the launch check. This is a single reading, without a performance baseline.

The APK passed `zipalign -c -P 16 4`. The connected phone reports 4 KB pages. Runtime behavior on a 16 KB device and ELF segment alignment remain open.

Supabase Auth health, Auth settings and Storage status returned HTTP 200. The REST gateway root returned HTTP 401 with an Invalid API key response using the configured legacy client key. The local fallback configurations contain the same key. These health routes establish reachability. Signed-in access is unverified. The public privacy and account deletion pages each returned HTTP 200. No deletion request was submitted.

`codex mcp login supabase` completed and the CLI listed OAuth. The connected plugin account did not list the target project. Project metadata, migration history and read-only schema checks returned permission errors, including the project metadata retry after OAuth. Staging fixtures were unavailable. No live writes, deployed-policy validation, signed-in journey tests or reconciliation were performed. GitHub push dry run succeeded. The user requested a push after completion, so the branch remains local.

Baseline c44c9b6 had 1,062 passing tests and clean analysis in the prior run. Flutter 3.47.6, Dart 3.13.5, JDK 21 on Windows.

| Check | Evidence |
|---|---|
| flutter analyze --no-pub | Clean in 26.1 seconds on first remediation pass |
| flutter test --no-pub --reporter expanded | 1,063 passed in 61 seconds including test/deletion_confirmation_test.dart. Added explicit success, null, empty, false, string and conflicting error cases. Existing layout and business logic tests retained. |
| node database/fee_replay_test.cjs | Passed on in-memory PGlite 0.6.3 with NODE_PATH pointing to sibling svr-db-regression/node_modules. Synthetic payments table, stub identity and parent helper. Reordered multi-month retry, retry after settlement, second installment, screenshot retry and invalid month rollback. No real concurrent connections or live data. |
| git diff --check | Clean for tracked changes |
| flutter devices and flutter emulators | No Android device or emulator. No device integration, TalkBack, notification, background, failure injection or real role journeys executed. |
| Supabase aggregate of overlapping pending periods | MCP denied permission. No count obtained. No deployed state inferred. |
| docker ps | Desktop daemon unavailable. Used embedded PostgreSQL for isolated SQL tests. |
| aapt dump badging on repository SVR V4.0.apk | com.svrtuition.app 4.0.0 build 24, min 24 target 36, arm64-v8a, armeabi-v7a and x86_64. Predates changes. |
| jarsigner -verify on repository SVR V4.0.aab | Reported jar verified with warning. Play identity unknown. Repository SHA256 54ADBFC7BC1B9B3230ABE8BA2F13540A4CF3C256F252C81674F2EF1215F63429 differs from workspace copy 5C85CBF1FE2BA9EAC8E4AC597A0184A34BBDC0254B7A4275AE41F87DD9E7B616. |
| flutter build appbundle --release --no-pub --dart-define-from-file=env.json | First attempt failed downloading Gradle. Cached 9.3.1 offline preflight lacked Kotlin dependencies. Retried with checksum-verified pinned 9.1.0. Prior build outputs preserved in sibling svr-before-remediation-outputs. |

No backend test suite, vulnerability scan, credential checks, staging migrations, Play upload, production deploy or real account deletion performed. No release approval. See MANUAL_RELEASE_CHECKLIST.md for remaining scenarios.

## Follow-up

A second full run after deletion copy edits failed in test/prompt_coordination_test.dart (dismissAll empties the active toast items). The captured tail did not include the stack. Inspection found delayed dismissal callbacks surviving provider disposal. lib/ui/toast.dart now cancels timers on removal, eviction, clear and disposal. Added a disposal regression without changing the earlier assertions. flutter test --no-pub test/prompt_coordination_test.dart --reporter expanded passed all eight. Roll back these two files together if toast timing regresses.

Gradle 9.3.1 online :app:preReleaseBuild without Dart defines failed as intended with the explicit missing production URL message. No signing files were replaced.

Final Flutter run after timer cleanup: flutter test --no-pub --concurrency=2 --reporter expanded passed all 1,064 tests in 142 seconds. flutter analyze --no-pub found no issues in 183.6 seconds. git diff --check passed with line-ending notices.

Pinned Gradle 9.1.0 compiled the release with --no-pub until Java compilation failed on IntegrationTestPlugin in the generated registrant. Concurrent Flutter operations may have affected generated metadata. A separate flutter build appbundle --release --dart-define-from-file=env.json regenerated the registrant without that entry. The helper script now uses the latter command. Kotlin plugin migration, SDK XML, deprecated Java options and missing Cupertino icon font warnings remain for compatibility review. No direct CupertinoIcons references found in lib.

Release retry passed in 99.1 seconds. build/app/outputs/bundle/release/app-release.aab (Flutter reports 91.3 MB), SHA-256 CC2FBDBC2EB03CE4A4CE238731AE58179488A9903D94823CB10DDCA25F5F7471. jarsigner -verify reported jar verified with self-signed/untrusted chain, missing timestamp and POSIX attribute warnings. keytool -printcert -jarfile showed the same first signer SHA-256 as the preserved prior build. Generated bundle manifest under build/app/intermediates/bundle_manifest/release/processApplicationManifestReleaseForBundle/AndroidManifest.xml shows com.svrtuition.app 4.0.0+24, min SDK 24, target 36. Play certificate comparison, available version code, bundletool inspection, debug build and device installation remain open.
