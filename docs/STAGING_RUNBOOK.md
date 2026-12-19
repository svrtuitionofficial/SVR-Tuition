# SVR Tuition — Staging, Isolation & Promotion Runbook

> **Current Live Status: LIVE STAGING PWA DEPLOYED & VERIFIED (`https://svr-tuition-staging.vercel.app`) — Flutter Firebase, Auth URLs & Promotion Gating Pending.**
> Completed live on 2026-12-19:
> 1. **Both official Vercel projects isolated** (`svr-tuition-app` & `svr-tuition`): all Preview-scoped env vars moved to **Production only** (`0` shared / `0` preview remaining), and `previewDeploymentsDisabled: true` enabled on both.
> 2. **Unlinked `$0` Hobby staging Vercel project deployed live**: `svr-tuition-staging` (`prj_x2K31VZ9v5txNEsLF01LNyOpwoFX`, `nodeVersion: "24.x"`, no Git link, 18/18 staging env vars incl. 3 `sensitive` secrets, `--remote-build` with `vercel.staging.json`), live at **`https://svr-tuition-staging.vercel.app`** (`dpl_2L4z8DHHEcyemzUhcDdEGiyDrMg7`, `READY`, zero runtime errors). Live verified: `/`, `/login` = `200`, `X-Robots-Tag: noindex, nofollow, noarchive`, `assetlinks.json` = `com.svrtuition.app.staging`, staging banner present, `nenjrenrkssffvbxbjtt` referenced (`vgdlqzytxbgphqfkqfyl` absent), `/api/cron/engagement` & `/api/cron/payment-reminders` = `401`.
> 3. **`SVR-Staging` (`nenjrenrkssffvbxbjtt`) provisioned, parity-verified & smoke-tested** against production `SVR_Tution` (`vgdlqzytxbgphqfkqfyl`): `5` enums, `2` sequences, `102` tables (all RLS enabled, `1,131/1,131` columns exact match), `6` views, `120` `public` functions, `3` `private` functions, `67` triggers, `390` indexes, `234` `public` policies, `6` `storage.buckets` + `6` `storage` policies, `13` realtime tables, `pg_trgm` enabled, **`pg_cron` intentionally NOT installed**, plus synthetic `seed_staging.sql`.
> 4. **Local gitignored configs & synthetic Auth verified**: `SVR-TUITION/.env.staging.local` (`staging:preflight` PASSED), `SVR Flutter/env.staging.json` (`staging_check.ps1 -ValidateOnly` PASSED), and 3 synthetic `.invalid` Auth accounts (`admin`/`tutor`/`student`, `email_confirm: true`, linked/enrolled in `[STAGING] Class 10 Mathematics`) verified with real sign-in + RLS + `get_auth_role()`.
>
> **Still Pending (User Handoff):** confirm `svr-tuition-staging → Settings → Cron Jobs` shows `0` crons, revoke the Vercel token pasted in chat (and optionally rotate the `SVR-Staging` secret key & legacy JWT secret), set `SVR-Staging` Site URL / Redirect URLs in Supabase Dashboard, inspect the 3 Vercel team-level shared env vars & enable 2FA, add Flutter `src/staging/google-services.json`, and choose GitHub Team (Path A) vs Free Operator CLI (Path B) for production promotion.

---

## 1. Verified Repository & Live Infrastructure State

| Component | Verified Live / Repo State | Next Required Action |
| --- | --- | --- |
| **Git Remotes & Base** | Official repo: `svrtuitionofficial/SVR-Tuition` (`main` at `8e5c874`, **no `staging` branch**). Local `origin` points to `Ajith-Anand-R/SVR-TUITION.git`; `svrtuitionofficial` points to `svrtuitionofficial/SVR-Tuition.git`. | Keep `svrtuitionofficial/main` untouched until Vercel Git auto-deploy is suppressed or CI promotion gating is active; always pass explicit `expected_base_sha` + `expected_commit_count`. |
| **GitHub Protections & Actions** | Private repo without GitHub Team: no enforced classic branch protection, rulesets, or `Production` Environment Required Reviewers. Default `GITHUB_TOKEN` is read contents/packages; **"Allow GitHub Actions to create and approve pull requests" is unchecked**. | Choose **Path A** (upgrade to GitHub Team/public for enforced `main` rulesets + `Production` Environment reviewers) or **Path B** (keep GitHub Free, keep `VERCEL_TOKEN`/prod secrets **out** of GitHub secrets, and promote via operator CLI checklist). |
| **Vercel Team `SVR`** | Team ID: `team_40EBWcgeT9ykKXwDVQzBTfHo` (slug `svr-4dcf`, Hobby). Dashboard showed **3 team-level shared env vars** (none attached to any of the 3 projects per API) and **2FA not enabled**. | Review/remove any unneeded team-level shared env vars; enable 2FA on Vercel account. |
| **Prod Vercel Project 1: `svr-tuition-app`** | `prj_YvQK3g0SrVEPPKaZHGy4UFyA55S0`, `framework: "nextjs"`, `nodeVersion: "24.x"`, domain `svr-tuition.vercel.app`. **Done:** 25/25 preview vars moved to `["production"]` (`28` total, `0` preview, `0` shared), `previewDeploymentsDisabled: true`. | Production intact. Optionally harden `main` Git auto-deploy (`VERCEL_DISABLE_GIT_AUTODEPLOY=1` + ignored build step or Git disconnect) once ready for Path A/B promotion. |
| **Prod Vercel Project 2: `svr-tuition`** | `prj_rTBW5O4B2g7CkcFvkI7340kmUMkK`, `framework: null`, domains `svr-tuitionmono.vercel.app`, `svr-tuition-pink.vercel.app` (older duplicate). **Done:** 23/23 preview vars moved to `["production"]` (`23` total, `0` preview, `0` shared), `previewDeploymentsDisabled: true`. | Left intact (not deleted). No Preview builds or shared creds remain. |
| **Staging Vercel Project: `svr-tuition-staging`** | `prj_x2K31VZ9v5txNEsLF01LNyOpwoFX`, `framework: "nextjs"`, `nodeVersion: "24.x"`, `previewDeploymentsDisabled: true`, **no Git link**, `envs: []`, `ssoProtection: { enabled: true, deploymentType: "all_except_custom_domains" }`. Pinned in gitignored `SVR-TUITION/staging.target.json`. | Add `SVR-Staging` env vars; verify/configure SSO protection before Flutter testing; deploy via `deploy-staging-vercel.mjs --execute --confirm DEPLOY_SVR_STAGING`. |
| **Supabase Production: `SVR_Tution`** | `vgdlqzytxbgphqfkqfyl` (`ap-south-1`, Healthy, PG `17.6.1.063`). **Read-only catalog checks only — never modified.** | Keep untouched during staging work. |
| **Supabase Staging: `SVR-Staging`** | `nenjrenrkssffvbxbjtt` (`ap-south-1`, Healthy, PG `17.12.0.010`). **Done:** exact schema parity verified against production (tables, columns, enums, sequences, views, functions, triggers, indexes, RLS, storage buckets/policies, realtime, `pg_trgm`), `pg_cron` intentionally skipped, synthetic `seed_staging.sql` applied. | Create synthetic `.invalid` Auth users; update Site URL & redirect URLs **after** first live `svr-tuition-staging` deploy. |

---

## 2. Database Provisioning & Auth Status for `SVR-Staging` (`nenjrenrkssffvbxbjtt`)

**Schema Status: PROVISIONED & PARITY-VERIFIED** (matching read-only catalog of `vgdlqzytxbgphqfkqfyl`, zero PII copied, zero `pg_cron` jobs scheduled).

### Verified Parity Summary
| Object Type | Production (`vgdlqzytxbgphqfkqfyl`) | Staging (`nenjrenrkssffvbxbjtt`) | Notes |
| --- | ---: | ---: | --- |
| `public` enums | 5 | 5 | Exact match |
| `public` sequences | 2 | 2 | Exact match |
| `public` tables (RLS enabled) | 102 (102) | 102 (102) | Exact match |
| `public` columns | 1,131 | 1,131 | 0 missing, 0 extra, 0 type/null diffs |
| `public` views | 6 | 6 | All 6 `security_invoker`; `student_payment_summary` uses `'paid'` |
| `public` functions (non-ext) | 120 | 120 | 0 `prosecdef` diffs, 0 ACL diffs (after `mock_submit` fix), logic match (only whitespace diffs on 8 helper fns) |
| `private` functions | 3 | 3 | Schema + functions revoked from `PUBLIC`/`anon`/`authenticated` |
| Triggers (`public` + `auth`) | 67 | 67 | Includes `on_auth_user_created` |
| `public` indexes | 390 | 390 | Exact match (incl. `idx_test_papers_uploaded_by`) |
| `public` RLS policies | 234 | 234 | Exact match |
| `storage.buckets` / policies | 6 / 6 | 6 / 6 | `avatars` public; 5 others private |
| `supabase_realtime` tables | 13 | 13 | Exact match |
| `pg_trgm` / `pg_cron` | 1 / 1 | 1 / 0 | `pg_cron` intentionally excluded on staging |

### Synthetic Seed Applied
- `SVR-TUITION/supabase/seed_staging.sql`: `3` `[STAGING]` batches, `7` `chat_settings` (with synthetic `staging-test@upi` VPA), `6` `file_limits`, `1` `analytics_daily` row.
- **Note for repo migration history:** Do **not** run generic `supabase db push` or `SVR-TUITION/supabase/seed.sql` against `SVR-Staging` — repository `migrations/` has duplicate date-only prefixes, unnumbered baseline `schema.sql`, and incompatible `seed.sql`. Wait for any future offline bootstrap consolidation before changing the migration pipeline.

### Security Advisor Notes (`nenjrenrkssffvbxbjtt`)
Mirroring production baseline, `get_advisors(type: "security")` reported 4 categories:
- `rls_enabled_no_policy` (`INFO`) — tables intentionally restricted to `service_role`/RPC only.
- `function_search_path_mutable` (`WARN`) — matches production function definitions.
- `anon_security_definer_function_executable` (`WARN`) — matches production ACLs (e.g. `check_referral_code`, `public_toppers`, `verify_certificate`).
- `authenticated_security_definer_function_executable` (`WARN`) — matches production ACLs for authenticated RPCs.

### Supabase Auth Outbound Behavior & Synthetic Users (Separate from App Sandboxing)
- `SVR-Staging` currently has **0 auth users**, **custom SMTP off** (but **Supabase's built-in default auth mailer still sends real mail**), **signup & email confirmation enabled**, **Site URL = `localhost:3000`**, and **no redirect URLs**.
- **Important distinction**: `src/lib/staging-guard.ts` sandboxes *app-level* Gmail/`nodemailer`, Web Push, WhatsApp, Google sync, and AI — **it does NOT intercept Supabase Auth's own server-side email delivery** (signup confirmations, password resets, magic links).
- **Required staging auth discipline**:
  - Use **synthetic RFC 2606 `.invalid` addresses only** (e.g., `staging.student@svr.invalid`, `staging.tutor@svr.invalid`, `staging.admin@svr.invalid`) created via Supabase Admin API / Dashboard with `email_confirm: true` so no real email is sent.
  - Before testing interactive signup/reset flows, either disable email confirmations/signups on `SVR-Staging` **or** configure a sandbox SMTP sink (e.g., Mailpit/Mailtrap) on `SVR-Staging`.
- **Deferred URL configuration (after first live deploy)**: Set `SVR-Staging` **Site URL** to `https://svr-tuition-staging.vercel.app` and **redirect URLs** to `https://svr-tuition-staging.vercel.app/auth/callback` and `svrtuition-staging://auth/callback`.

---

## 3. Vercel Staging Deployment (Unlinked Hobby Project + Operator CLI)

Both official projects (`svr-tuition-app`, `svr-tuition`) are already isolated from Preview builds and Preview-scoped secrets. Staging uses the separate unlinked project `svr-tuition-staging` (`prj_x2K31VZ9v5txNEsLF01LNyOpwoFX`) so you never need to push a `staging` branch to `svrtuitionofficial/SVR-Tuition`.

*Why `vercel.staging.json` (`crons: []`) is mandatory:* Vercel Hobby permits up to 100 daily cron jobs per project (executed on the canonical `--prod` deployment). Using `--local-config vercel.staging.json` ensures staging registers zero crons while production `vercel.json` remains untouched.

### Remaining One-Time Setup (User Handoff)
1. **Add `SVR-Staging` env vars** on Vercel project **`svr-tuition-staging`** (`prj_x2K31VZ9v5txNEsLF01LNyOpwoFX`):
   - `APP_ENV=staging`
   - `NEXT_PUBLIC_APP_ENV=staging`
   - `NEXT_PUBLIC_SUPABASE_URL=https://nenjrenrkssffvbxbjtt.supabase.co`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY=<SVR-Staging publishable/anon key>`
   - `SUPABASE_SERVICE_ROLE_KEY=<SVR-Staging service_role key>`
   - `NEXT_PUBLIC_APP_URL=https://svr-tuition-staging.vercel.app`
   - `CRON_SECRET=<fresh random staging secret>`
   - `FILE_ACCESS_SECRET=<fresh random staging secret>`
   - `STAGING_DISABLE_CRONS=true`
   - Leave Gmail, Google Drive/Sheets, AI, and VAPID **unset**.
2. **Create gitignored `SVR-TUITION/.env.staging.local`** from `SVR-TUITION/.env.staging.example` with those exact same `SVR-Staging` values. (`SVR-TUITION/staging.target.json` is already created and gitignored!)
3. **Check `svr-tuition-staging` SSO Deployment Protection**: Vercel created the project with `ssoProtection: { enabled: true, deploymentType: "all_except_custom_domains" }`. Note that non-browser API calls (e.g., from Flutter) will receive a Vercel SSO prompt on protected URLs unless protection is adjusted for staging or a bypass header is used.
4. **Install Vercel CLI** (once, if not already installed) and check dry-run preflight:
   ```powershell
   cd SVR-TUITION
   npm.cmd run staging:preflight
   ```
5. **Deploy staging (never passes token in CLI argv; use `--remote-build` on Windows to avoid Vercel CLI `builders-vlt` symlink `EPERM` errors and build with Vercel's real Sensitive env vars):**
   ```powershell
   cd SVR-TUITION
   $env:VERCEL_TOKEN = "<staging-scoped-vercel-token>"
   node scripts/deploy-staging-vercel.mjs --remote-build --execute --confirm DEPLOY_SVR_STAGING
   ```
   *What `--execute` verifies fail-closed before deploying:* live `GET /v9/projects/<id>` matches `staging.target.json`, has **no Git `link`**, contains zero inherited prod Gmail/Google/Supabase vars, verifies `vercel.staging.json` has `"crons": []`, runs inside a stripped child env (dropping stray shell secrets), and deploys with `--local-config vercel.staging.json`. Without `--remote-build`, it builds locally and asserts `.vercel/output/config.json` has zero crons before `vercel deploy --prebuilt --prod --local-config vercel.staging.json`.

---

## 4. Flutter Staging Setup (`SVR Flutter`)

1. Register `com.svrtuition.app.staging` in a non-production Firebase project and place `google-services.json` at `SVR Flutter/android/app/src/staging/google-services.json` (gitignored).
2. Create `SVR Flutter/env.staging.json` from `SVR Flutter/env.staging.example.json` using `SVR-Staging` URL/anon key, `API_URL=https://svr-tuition-staging.vercel.app`, `DEEP_LINK_SCHEME=svrtuition-staging`, and `ANDROID_APPLICATION_ID=com.svrtuition.app.staging`.
3. Validate defines fail-closed (`-ValidateOnly`), then run analysis/tests/debug APK build:
   ```powershell
   cd "SVR Flutter"
   powershell -ExecutionPolicy Bypass -File tool/staging_check.ps1 -Defines env.staging.json -ValidateOnly
   powershell -ExecutionPolicy Bypass -File tool/staging_check.ps1 -Defines env.staging.json -BuildApk
   ```

---

## 5. Viable Promotion Paths (No Unenforced Gate Assumptions)

`.github/workflows/promote-to-production.yml` enforces official repo identity (`svrtuitionofficial/SVR-Tuition`), exact `source_sha` ancestry on `source_branch`, exact `expected_base_sha` + `expected_commit_count` (blocking unrelated commits), pending `SVR-TUITION/supabase/migrations/*` confirmation, `Staging CI Checks` completion on that exact SHA, `VERCEL_PROJECT_ID` exclusion against staging/secondary projects, `VERCEL_DISABLE_GIT_AUTODEPLOY=1` on Vercel production, and fails closed if `production` Environment lacks enforced `required_reviewers`.

- **Path A — Automated One-Click GitHub Promotion (requires GitHub Team or public repo):**
  1. Enable branch ruleset on `main` (require PR + `Staging CI Checks`) and add **Required Reviewers** to GitHub `production` Environment.
  2. Store production secrets strictly in the `production` Environment (`VERCEL_TOKEN`, `VERCEL_ORG_ID`, `VERCEL_PROJECT_ID`, `PROD_FLUTTER_ENV_JSON`, `PROD_GOOGLE_SERVICES_JSON`, `PROD_ANDROID_KEYSTORE_BASE64`, `PROD_ANDROID_KEY_PROPERTIES`, `PROD_UPLOAD_CERT_SHA256`) and vars `STAGING_VERCEL_PROJECT_ID` (`prj_x2K31VZ9v5txNEsLF01LNyOpwoFX`) / `SECONDARY_VERCEL_PROJECT_ID` (`prj_rTBW5O4B2g7CkcFvkI7340kmUMkK`).
  3. Trigger `Promote Tested Revision to Production` (`workflow_dispatch`) with `source_sha`, `source_branch`, `expected_base_sha` (e.g. `8e5c874e2cc0267bf1137a15a41aa383be164637` or latest `prod-*` tag), `expected_commit_count`, and `confirm_promote=PROMOTE_TO_PRODUCTION`. uDeploy happens via `vercel deploy --prebuilt --prod` directly from `source_sha` without merging to `main` first.

- **Path B — Operator-Enforced Promotion ($0 on GitHub Free Private Repo):**
  1. Keep `VERCEL_TOKEN` **out** of GitHub repository secrets so no unapproved workflow trigger can deploy to production (`promote-to-production.yml` fails closed on `required_reviewers` anyway).
  2. Ensure both official Vercel projects suppress Git auto-deploys (`VERCEL_DISABLE_GIT_AUTODEPLOY=1` + `VERCEL_BLOCK_PREVIEW=1` or Git disconnected).
  3. After staging sign-off on exact commit `<SHA>`, run from clean worktree:
     ```powershell
     cd SVR-TUITION
     node scripts/check-promotion-readiness.mjs --repo svrtuitionofficial/SVR-Tuition --source-sha <SHA> --expected-base-sha 8e5c874e2cc0267bf1137a15a41aa383be164637 --expected-commit-count <N> --confirm PROMOTE_TO_PRODUCTION
     npx.cmd tsc --noEmit; npm.cmd run lint; npm.cmd test
     ```
     Apply any listed `supabase/migrations/*.sql` to production Supabase first, pull prod Vercel env and verify with `--verify-vercel-env ... --require-autodeploy-disabled`, deploy via `vercel deploy --prebuilt --prod`, and build Flutter release locally with `tool/release_check.ps1` (`--flavor prod`).

---

## 6. Rollback & Residual Limitations

- **PWA Rollback**: Re-promote the previous clean Vercel deployment (`svr.tuition.official@gmail.com`) or re-run promotion with the prior `prod-*` tag SHA.
- **Database Rollback**: CI never runs or reverts SQL DDL automatically; use reviewed rollback scripts (`SVR Flutter/database/*_rollback.sql`) or Supabase backups/PITR.
- **Flutter Rollback**: Halt Play Console staged rollout or build a higher `versionCode` from the reverted commit.
- **Residual Limitations**: Live deploy of `svr-tuition-staging` (pending env vars + Vercel CLI install), `svr-tuition-staging` SSO Deployment Protection review, Vercel 2FA + 3 team shared env vars check, synthetic Auth user creation + deferred Site/Redirect URLs, Flutter `src/staging/google-services.json`, GitHub Team upgrade (or staying on Operator Path B), iOS macOS/Xcode staging scheme setup, and manual Play Console AAB upload remain external prerequisites.
