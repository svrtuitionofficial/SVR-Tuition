-- Admin workspace scopes (2026-10-03): limit what a sub-admin sees in the app. Idempotent. Apply via the
-- Supabase SQL Editor (as postgres).
--
--  * APP-LEVEL scoping only. A row here hides workspaces in the admin UI (web `src/lib/admin-scope.ts`,
--    Flutter `lib/auth/admin_scope.dart`); database permissions still treat the account as an admin, so
--    give limited access only to trusted staff.
--  * No row = full access. `sections` lists the workspaces the admin may open:
--    people | batches | academics | finance | insights. An empty list = no workspaces.
--  * Every admin can read the table (the app reads its own row; Admin Access lists everyone read-only).
--    Only a FULL admin (an admin without a row) may insert, update or delete rows.
--  * The app works before this runs: every admin is treated as a full admin and the Admin Access screen
--    shows a "Workspaces are not enabled yet" notice instead of failing.

-- 1. Table ---------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.admin_scopes (
    admin_id   uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    sections   text[] NOT NULL DEFAULT '{}'
               CHECK (sections <@ ARRAY['people', 'batches', 'academics', 'finance', 'insights']::text[]),
    updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- 2. Helpers -------------------------------------------------------------------------------------------
-- A full admin is an admin with no admin_scopes row.
CREATE OR REPLACE FUNCTION public.is_full_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT public.get_auth_role() = 'admin'
       AND NOT EXISTS (SELECT 1 FROM public.admin_scopes s WHERE s.admin_id = auth.uid());
$$;

REVOKE ALL ON FUNCTION public.is_full_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_full_admin() TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_scopes_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    NEW.updated_at := now();
    IF NEW.updated_by IS NULL THEN
        NEW.updated_by := auth.uid();
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_admin_scopes_updated_at ON public.admin_scopes;
CREATE TRIGGER trg_admin_scopes_updated_at BEFORE INSERT OR UPDATE ON public.admin_scopes
    FOR EACH ROW EXECUTE FUNCTION public.admin_scopes_touch_updated_at();

-- 3. Access: admins read, full admins write ------------------------------------------------------------
ALTER TABLE public.admin_scopes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins read admin scopes" ON public.admin_scopes;
CREATE POLICY "Admins read admin scopes" ON public.admin_scopes
    FOR SELECT TO authenticated
    USING ((select public.get_auth_role()) = 'admin');

DROP POLICY IF EXISTS "Full admins insert admin scopes" ON public.admin_scopes;
CREATE POLICY "Full admins insert admin scopes" ON public.admin_scopes
    FOR INSERT TO authenticated
    WITH CHECK ((select public.is_full_admin()) AND admin_id <> (select auth.uid()));

DROP POLICY IF EXISTS "Full admins update admin scopes" ON public.admin_scopes;
CREATE POLICY "Full admins update admin scopes" ON public.admin_scopes
    FOR UPDATE TO authenticated
    USING ((select public.is_full_admin()))
    WITH CHECK ((select public.is_full_admin()) AND admin_id <> (select auth.uid()));

DROP POLICY IF EXISTS "Full admins delete admin scopes" ON public.admin_scopes;
CREATE POLICY "Full admins delete admin scopes" ON public.admin_scopes
    FOR DELETE TO authenticated
    USING ((select public.is_full_admin()));

REVOKE ALL ON public.admin_scopes FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.admin_scopes TO authenticated;

-- 4. Let PostgREST see the new table without a restart --------------------------------------------------
NOTIFY pgrst, 'reload schema';
