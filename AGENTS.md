# AGENTS.md — AI Coding Agent Guide

Authoritative guide for any AI coding agent (Claude Code, Codex, Cursor, Antigravity, etc.) working in the **SVR Tuition** monorepo.

## Repository Map

| Directory | Stack | Purpose |
| --- | --- | --- |
| `SVR-TUITION/` | Next.js 16, React 19, TypeScript, Tailwind CSS, Supabase, Vercel | Web app / PWA + 75 serverless `/api` routes |
| `SVR Flutter/` | Flutter, Dart 3.12+, Riverpod, `go_router`, Supabase | Android / iOS / macOS mobile app (primary mobile client) |
| `docs/` | Markdown + SQL | Monorepo runbooks, engineering audits, and production rollback SQL |
| `.github/workflows/` | GitHub Actions | Staging CI, guarded production promotion, cron/keep-alive jobs |

> **Do not rename** `SVR-TUITION/` or `SVR Flutter/` — Vercel's Root Directory, `.github/workflows/staging-ci.yml`, and `.github/workflows/promote-to-production.yml` depend on these exact paths.

*(Note: the legacy React Native app `svr-tuition-mobile/` was removed in commit `ec84f4e`; Flutter is the sole mobile app.)*

## Verification Commands

Always run the relevant checks for the app(s) you modify:

### `SVR-TUITION/` (Web / API)
```powershell
cd SVR-TUITION
node ./node_modules/vitest/vitest.mjs run <test-file>   # fast targeted tests (avoid npx.ps1 restriction on Windows)
node ./node_modules/typescript/bin/tsc --noEmit         # type-check
npm run lint                                            # ESLint
npm run build                                           # full production build (when changing routes/config)
```

### `SVR Flutter/` (Mobile)
```powershell
cd "SVR Flutter"
dart analyze <changed-files>    # fast targeted static analysis
flutter analyze                 # full analysis
flutter test                    # unit & widget tests
```

Read `SVR Flutter/CLAUDE.md` and `SVR Flutter/CONVENTIONS.md` before making non-trivial Flutter changes.

## Where Things Live

- **Shared business logic** exists in both TS (`SVR-TUITION/src/lib/`) and Dart (`SVR Flutter/lib/lib/`):
  - Fee math / dues / schedules (`finance-math.ts`, `tuition-dues.ts`, `fee_engine.dart`)
  - Bank statement parsing & UTR matching (`bank-statement.ts`, `bank_statement.dart`)
  - Quiz text parser (`quiz-parse.ts`, `quiz_parse.dart`)
  - Dropout / churn risk (`churn-risk.ts`, `churn_risk.dart`)
  - Report cards & receipts (`report-card/`, `receipt.ts`, `report_card.dart`, `receipt.dart`)
  - Bounded concurrency pools (`pool.ts`, `cron.ts` `runPool`, `pool.dart`)
  - Fast native-zlib ZIP generation (`SVR-TUITION/src/lib/fast-zip.ts`)
  - Isolate JSON helpers (`SVR Flutter/lib/lib/isolates.dart`)
- **Database migrations:** `SVR-TUITION/supabase/migrations/` (never edit applied migrations; add a new timestamped migration).
- **Historical / one-off SQL:** `SVR-TUITION/supabase/legacy/` and `SVR Flutter/database/`.
- **Production rollback SQL:** `docs/rollback/`.
- **Ad-hoc diagnostic scripts:** `SVR-TUITION/scripts/diagnostics/`.
- **Flutter audits & checklists:** `SVR Flutter/docs/audits/` and `SVR Flutter/docs/releases/`.

## Non-Negotiable Safety Rules

1. **Never commit secrets or binaries:** `.env*`, `env.json`, `*.jks`, `*.keystore`, `*.aab`, `*.apk`, `playwright-report/`, `test-results/`.
2. **Never run destructive production actions** (production migrations, promotion workflow, force pushes) without explicit user approval.
3. **Keep changes minimal and verified:** run targeted tests/type-checks/analysis after every edit, and keep diffs scoped to the task.
4. **Watch the two `runPool` helpers in `SVR-TUITION`:**
   - `@/lib/pool` returns `PromiseSettledResult<R>[]` (for value-returning workers).
   - `@/lib/cron` returns `{ started, stoppedByDeadline }` (for `void` workers).
5. **Respect Windows PowerShell rules:** when PowerShell blocks `npx.ps1`, invoke Node binaries directly (`node ./node_modules/vitest/vitest.mjs`, `node ./node_modules/typescript/bin/tsc`).
