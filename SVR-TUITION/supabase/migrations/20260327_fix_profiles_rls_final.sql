-- Fix RLS recursion in profiles table using a SECURITY DEFINER function
-- This script replaces all previous profile policies

-- Disable RLS temporarily
ALTER TABLE public.profiles DISABLE ROW LEVEL SECURITY;

-- Drop ALL possible existing policies on profiles to prevent conflicts
DROP POLICY IF EXISTS "Admins can view all profiles" ON public.profiles;
DROP POLICY IF EXISTS "Tutors can view own and student profiles" ON public.profiles;
DROP POLICY IF EXISTS "Students can view own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
DROP POLICY IF EXISTS "Admins can update any profile" ON public.profiles;
DROP POLICY IF EXISTS "Admins can insert profiles" ON public.profiles;
DROP POLICY IF EXISTS "Anyone authenticated can view all students" ON public.profiles;
DROP POLICY IF EXISTS "Admins can manage all profiles" ON public.profiles;
DROP POLICY IF EXISTS "Tutors can view students" ON public.profiles;
DROP POLICY IF EXISTS "Staff can view student profiles" ON public.profiles;

-- Create a helper function to securely check role without recursion
-- SECURITY DEFINER means it runs with the privileges of the creator (bypassing RLS)
CREATE OR REPLACE FUNCTION public.get_auth_role()
RETURNS user_role AS $$
    SELECT role FROM public.profiles WHERE id = auth.uid();
$$ LANGUAGE sql SECURITY DEFINER SET search_path = public;

-- Re-enable RLS
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- 1. Everyone can view their own profile
CREATE POLICY "Users can view own profile" ON public.profiles
    FOR SELECT TO authenticated
    USING (id = auth.uid());

-- 2. Staff (Admins and Tutors) can view ALL students
CREATE POLICY "Staff can view student profiles" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        get_auth_role() IN ('admin', 'tutor')
        AND role = 'student'
    );

-- 3. Admins can view and manage everything
CREATE POLICY "Admins search help" ON public.profiles
    FOR SELECT TO authenticated
    USING (get_auth_role() = 'admin');

CREATE POLICY "Admins manage all" ON public.profiles
    FOR ALL TO authenticated
    USING (get_auth_role() = 'admin');

-- 4. Users can update their own profile fields
CREATE POLICY "Users update own" ON public.profiles
    FOR UPDATE TO authenticated
    USING (id = auth.uid());
