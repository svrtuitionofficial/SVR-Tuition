# Security Architecture & Governance

Canonical configuration sources (always prefer code over duplicated prose):
* Rate limits & route classes: `SVR-TUITION/src/lib/rate-limit.ts`
* Security headers & CSP: `SVR-TUITION/next.config.ts`
* Auth proxy & role access: `SVR-TUITION/src/proxy.ts` & `SVR-TUITION/src/lib/role-permissions.ts`
* Cron auth: `SVR-TUITION/src/lib/cron-auth.ts`
* File upload guards: `SVR-TUITION/src/lib/file-validation.ts`

## 1. Authentication & Session Management

* Powered by **Supabase Auth** via `@supabase/ssr` (`src/lib/supabase/middleware.ts`, `src/lib/supabase/server.ts`).
* Session cookies are configured with `path: '/'`, `sameSite: 'lax'`, `maxAge` (180 days), and `secure: true` in production (`httpOnly` is not explicitly overridden in `src/lib/supabase/middleware.ts`).
* Native Flutter API calls authenticate via `Authorization: Bearer <token>`, bypassing cookie refresh in `src/proxy.ts` and verified inside route handlers.
* Server Action `getCurrentUser()` in `src/app/auth/actions.ts` is memoized per-request with `React.cache()`.
* **Supabase Free Plan Note:** Auth Leaked Password Protection requires Supabase Pro+ and is not enabled on the current Free tier; treat as an accepted free-tier limitation compensated by strong password UI checks and route-specific rate limits.

## 2. Rate Limiting (`src/lib/rate-limit.ts`)

* **Algorithm:** Per-instance **fixed-window** in-memory `Map` with **FIFO insertion-order eviction** (`maxSize = 20000`), plus atomic Postgres-backed `dbRateLimit()` for expensive endpoints (`api_rate_limit_hit`, service role only).
* **Owner-Approved Policy (2026-12-25, scheduled for future security review):**
  * `ratelimit.auth = 300/min` and `ratelimit.api = 3000/min` are **intentionally kept** because tutors run bulk approval actions over shared center WiFi.
  * Stricter per-session / per-route limits in `API_LIMITS` remain enforced (`auth: 30/10m`, `password: 30/10m`, `ai: 10/m`, `notify: 60/m`, `report: 120/m`, `export: 10/m`, `upload: 60/m`, `file: 300/m`, `metrics: 120/m (ip)`, `write: 900/m`, `read: 600/m`, `API_IP_CEILING = 6000/min`).
  * `checkApiRateLimit()` emits abuse-monitoring warnings (`[rate-limit] 429 ...`, route class + path only, no PII/tokens/IPs) on every block.
* **Known Operational Behaviors:**
  * `dbRateLimit()` **fails open** on missing table/RPC/network errors so a limiter outage cannot break the app (logs once per instance).
  * `isCronRequest()` uses constant-time `safeEqual()` for `CRON_SECRET`, and exempts `/api/cron/*` paths from `checkApiRateLimit()` (each cron route enforces `isAuthorizedCronRequest()` with `timingSafeEqual`).

## 3. HTTP Security Headers & CSP (`next.config.ts`)

* Global headers: `HSTS` (`63072000; includeSubDomains; preload`), `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`, `X-XSS-Protection`, `Referrer-Policy: strict-origin-when-cross-origin`.
* **`Permissions-Policy` (Owner-Approved 2026-12-25, scheduled for future security review):** `camera=(self), microphone=(self), geolocation=(), interest-cohort=()` — `microphone=(self)` is intentionally enabled for voice notes.
* **CSP:** dynamically appends `NEXT_PUBLIC_SUPABASE_URL` origin/WebSocket (`supabaseConnectSources`) to `connect-src`. `frame-src` permits `'self'`, `*.google.com`, `*.supabase.co`, and `*.supabase.in`. Note: `'unsafe-eval' 'unsafe-inline'` and `img-src ... http:` remain active and are candidates for future hardening.
* **Staging builds:** add `X-Robots-Tag: noindex, nofollow, noarchive`.

## 4. Telemetry & Privacy

* Production builds mount cookie-free **Vercel Web Analytics** and **Vercel Speed Insights** via `src/components/ui/VercelAnalytics.tsx` (disabled when `isStaging()` is true).
* `sanitizeTelemetryUrl()` (`src/lib/vercel-analytics.ts`) drops `/auth*`, `/api/*`, `/reset-password`, and `/forgot-password`, strips query strings/hashes on portal routes, and keeps only `utm_*` params on public pages.
* `/_vercel/` bypasses both `src/proxy.ts` and `public/sw.js`.
* **Compliance Follow-up:** Review `/verify/<token>` route scrubbing and ensure DPDPA 2023 / Play Data Safety disclosures reflect cookie-free Vercel Analytics & Speed Insights.

## 5. File Upload Validation (`src/lib/file-validation.ts`)

* Enforces **extension-based** allowlists and per-entity size limits (see `src/types/database.ts`): `avatar` (2 MB), `chat_attachment` (4 MB), `homework` / `homework_submission` (10 MB), `test_submission` (15 MB), `test_paper` (20 MB), `corrected_submission` (25 MB; blocks executable extensions via `BLOCKED_CORRECTED_EXTENSIONS`).

## 6. Database RLS & Advisors

* All **`103`+ live public tables** have RLS enabled (including `work_done_entries`, with zero direct student/parent `SELECT` policy — redacted access runs solely through `public.get_shared_work_done`).
* `SECURITY DEFINER` `search_path` warnings were reduced to **0** via `20261225150000_advisor_hardening_and_dedup_indexes.sql`.
* Only 3 intentionally public RPCs remain executable by `anon`: `public.check_referral_code(text)`, `public.public_toppers(integer)`, and `public.verify_certificate(text)`.
* Public account deletion lives at `/delete-account` (`POST /api/account/delete`).
