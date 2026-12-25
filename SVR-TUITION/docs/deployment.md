# Production Deployment, Crons & Disaster Recovery

Canonical config files:
* Production Vercel config: `SVR-TUITION/vercel.json`
* Staging Vercel config: `SVR-TUITION/vercel.staging.json`
* Backup & restore runbook (free plan): `SVR-TUITION/supabase/BACKUP_RECOVERY.md`
* Staging & promotion runbook: `docs/STAGING_RUNBOOK.md`

## 1. Live Infrastructure Topology

| System | Identifier / Setting | Notes |
| :--- | :--- | :--- |
| Vercel Team | `SVR` (`team_40EBWcgeT9ykKXwDVQzBTfHo`) | Hobby (free) plan |
| Vercel Production | `svr-tuition-app` (`prj_YvQK3g0SrVEPPKaZHGy4UFyA55S0`) | `svr-tuition.vercel.app`, Node `24.x`, region `bom1` |
| Vercel Staging | `svr-tuition-staging` (`prj_x2K31VZ9v5txNEsLF01LNyOpwoFX`) | Unlinked, Node `24.x`, region `bom1`, `crons: []` |
| Vercel Legacy Duplicate | `svr-tuition` (`prj_rTBW5O4B2g7CkcFvkI7340kmUMkK`) | `framework: null`, `iad1` (consider pausing to save Hobby build minutes) |
| Supabase Production | `SVR_Tution` (`vgdlqzytxbgphqfkqfyl`) | `ap-south-1` (Mumbai), Postgres `17.6`, Free plan |
| Supabase Staging | `SVR-Staging` (`nenjrenrkssffvbxbjtt`) | `ap-south-1` (Mumbai), Postgres `17.12`, Free plan |

Functions run in **`bom1` (Mumbai)** via `"regions": ["bom1"]` (`vercel.json` / `vercel.staging.json`) and `functionDefaultRegions: ["bom1"]`, co-located with Supabase `ap-south-1`.

## 2. Build & Runtime Settings

* **Framework:** Next.js 16 (App Router, `src/proxy.ts` proxy runtime)
* **Root Directory:** `SVR-TUITION`
* **Node.js Version:** `24.x`
* **Build Command:** `next build` (`npm.cmd run build` on Windows PowerShell)

## 3. Environment Variables (Core + Staging Isolation)

Configure in Vercel Dashboard (`Production` only on `svr-tuition-app`; staging values only on `svr-tuition-staging`):
`NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `NEXT_PUBLIC_APP_URL`, `CRON_SECRET`, `FILE_ACCESS_SECRET`, `NEXT_PUBLIC_VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `GMAIL_USER`, `GMAIL_APP_PASSWORD`, `GOOGLE_SERVICE_ACCOUNT_EMAIL`, `GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY`, `GOOGLE_SHEETS_SPREADSHEET_ID`, `GOOGLE_DRIVE_ROOT_FOLDER_ID`, plus control flags `APP_ENV`, `NEXT_PUBLIC_APP_ENV`, `STAGING_DISABLE_CRONS`, and `RATE_LIMIT_ENABLED`.

## 4. Scheduled Cron Jobs (`SVR-TUITION/vercel.json`)

Staging registers **zero** crons (`vercel.staging.json`: `"crons": []`). Production schedules **8** daily/weekly/monthly crons:

| Path | Schedule (UTC) | Purpose |
| :--- | :--- | :--- |
| `/api/cron/payment-reminders` | `0 3 10-12 * *` | Fee reminders (10th–12th of month; idempotency via `cron_sent_items`) |
| `/api/cron/daily-reminders` | `30 13 * * *` | 7:00 PM IST homework due tomorrow + tomorrow's tests |
| `/api/cron/homework-due-today` | `30 2 * * *` | 8:00 AM IST homework due today |
| `/api/cron/engagement` | `30 3 * * *` | Daily engagement/streak nudges |
| `/api/cron/fee-due` | `30 3 * * *` | Daily fee-due checks |
| `/api/cron/weekly-report` | `0 4 * * 1` | Monday weekly report |
| `/api/cron/daily-backup` | `30 21 * * *` | 3:00 AM IST Google Drive backup (14-day retention) |
| `/api/cron/scheduled-messages` | `0 1 * * *` | Scheduled message dispatch |

Every cron route calls `isAuthorizedCronRequest(request)` (`src/lib/cron-auth.ts`), which checks `Authorization: Bearer` or `x-cron-secret` using constant-time `timingSafeEqual`, enforces `STAGING_DISABLE_CRONS=true`, and fails closed when `CRON_SECRET` is missing in staging or production.

## 5. Disaster Recovery (Free Plan)

Continuous WAL PITR is **not** available on the Supabase Free plan. Follow [`supabase/BACKUP_RECOVERY.md`](../supabase/BACKUP_RECOVERY.md) for:
* Automated daily Google Drive exports (`/api/cron/daily-backup`, 14-day retention, 24h RPO).
* Pre-migration manual `pg_dump` snapshots and `SVR-Staging` restore drills.

## 6. Health & Audit Scripts

```bash
node scripts/check-connectivity.mjs
node scripts/score-production-audit.mjs
node scripts/performance-audit.mjs
```
