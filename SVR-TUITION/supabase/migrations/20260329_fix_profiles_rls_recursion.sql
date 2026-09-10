-- Fix infinite recursion in profiles RLS policies
-- Root cause: profiles policies queried public.profiles directly in USING/WITH CHECK clauses.

-- Helper function runs as definer so role lookup is not blocked by RLS.
CREATE OR REPLACE FUNCTION public.get_auth_role()
RETURNS user_role AS $$
    SELECT p.role
    FROM public.profiles p
    WHERE p.id = auth.uid()
    LIMIT 1;
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp;

-- Ensure the definer is the table owner role so the helper bypasses RLS safely.
ALTER FUNCTION public.get_auth_role() OWNER TO postgres;

REVOKE ALL ON FUNCTION public.get_auth_role() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_auth_role() TO authenticated;

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- Remove all existing profiles policies to guarantee recursive ones are gone.
DO $$
DECLARE
    pol RECORD;
BEGIN
    FOR pol IN
        SELECT policyname
        FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'profiles'
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.profiles', pol.policyname);
    END LOOP;
END $$;

CREATE POLICY "Profiles select own" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = auth.uid());

CREATE POLICY "Profiles select students for staff" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        role = 'student'
        AND (SELECT public.get_auth_role()) IN ('admin', 'tutor')
    );

CREATE POLICY "Profiles select all for admin" ON public.profiles
    FOR SELECT TO authenticated
    USING ((SELECT public.get_auth_role()) = 'admin');

CREATE POLICY "Profiles update own" ON public.profiles
    FOR UPDATE TO authenticated
    USING (id = auth.uid())
    WITH CHECK (id = auth.uid());

CREATE POLICY "Profiles update all for admin" ON public.profiles
    FOR UPDATE TO authenticated
    USING ((SELECT public.get_auth_role()) = 'admin')
    WITH CHECK ((SELECT public.get_auth_role()) = 'admin');

CREATE POLICY "Profiles insert self or admin" ON public.profiles
    FOR INSERT TO authenticated
    WITH CHECK (
        auth.uid() = id
        OR (SELECT public.get_auth_role()) = 'admin'
    );

CREATE POLICY "Profiles delete admin only" ON public.profiles
    FOR DELETE TO authenticated
    USING ((SELECT public.get_auth_role()) = 'admin');
