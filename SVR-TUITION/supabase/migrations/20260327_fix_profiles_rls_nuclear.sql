-- FINAL RECURSION & CONFLICT FIX
-- This script completely resets all profile policies and uses a safe role-check function

-- 1. Create a helper function to securely check role without recursion
-- This function runs with the privileges of the creator (SECURITY DEFINER)
CREATE OR REPLACE FUNCTION public.get_auth_role()
RETURNS user_role AS $$
    SELECT role FROM public.profiles WHERE id = auth.uid();
$$ LANGUAGE sql SECURITY DEFINER SET search_path = public;

-- 2. Drop ALL existing policies on the profiles table using a PL/pgSQL block
DO $$ 
DECLARE 
    pol record;
BEGIN 
    FOR pol IN 
        SELECT policyname 
        FROM pg_policies 
        WHERE tablename = 'profiles' 
          AND schemaname = 'public' 
    LOOP 
        EXECUTE format('DROP POLICY %I ON public.profiles', pol.policyname);
    END LOOP; 
END $$;

-- 3. Re-enable RLS
ALTER TABLE public.profiles DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- 4. Create the new, non-recursive policies
-- Everyone can view their own profile
CREATE POLICY "Users view own" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = auth.uid());

-- Staff (Admins and Tutors) can view ALL students
CREATE POLICY "Staff view students" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        get_auth_role() IN ('admin', 'tutor')
        AND role = 'student'
    );

-- Admins can view and manage everything
CREATE POLICY "Admins full view" ON public.profiles
    FOR SELECT TO authenticated
    USING (get_auth_role() = 'admin');

CREATE POLICY "Admins full manage" ON public.profiles
    FOR ALL TO authenticated
    USING (get_auth_role() = 'admin');

-- Users can update their own profile fields
CREATE POLICY "Users update self" ON public.profiles
    FOR UPDATE TO authenticated
    USING (id = auth.uid());
