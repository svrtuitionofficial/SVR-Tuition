-- 2026-09-28: per-user push preferences. Idempotent.
--
-- profiles.notification_prefs (IST times):
--   {"mute":{"chat":bool,"academic":bool,"fees":bool,"announcements":bool},
--    "quiet":{"enabled":bool,"start":"21:00","end":"07:00"}}
-- Read by src/lib/send-push.ts (push suppressed, in-app rows still written) and the app's
-- notification settings screen. Users write it through the existing "Profiles update own" RLS
-- policy; protect_profile_privileged_columns() only guards role/suspension/payment-lock columns,
-- so no trigger change is needed.

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS notification_prefs jsonb NOT NULL DEFAULT '{}'::jsonb
  CHECK (jsonb_typeof(notification_prefs) = 'object');
