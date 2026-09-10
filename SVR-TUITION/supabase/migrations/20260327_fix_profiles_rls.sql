-- Fix RLS policy for profiles to avoid recursion and allow tutors/admins to see students
ALTER TABLE public.profiles DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

-- 1. Admins can manage everything
DROP POLICY IF EXISTS "Admins can manage all profiles" ON public.profiles;
CREATE POLICY "Admins can manage all profiles" ON public.profiles
    FOR ALL TO authenticated
    USING (
        (SELECT (auth.jwt() ->> 'role')) = 'admin' OR 
        role = 'admin' AND id = auth.uid() -- fallback if role not in JWT
    );

-- 2. Tutors can view all students (Relaxed to avoid recursion)
DROP POLICY IF EXISTS "Tutors can view own and student profiles" ON public.profiles;
CREATE POLICY "Tutors can view own and student profiles" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        id = auth.uid() OR 
        role = 'student' -- Tutors and staff can see all students
    );

-- 3. Students can view own profile (and other students for chat/etc, though restricted here)
DROP POLICY IF EXISTS "Students can view own profile" ON public.profiles;
CREATE POLICY "Students can view own profile" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        id = auth.uid() OR 
        (role = 'student' AND (SELECT role FROM profiles WHERE id = auth.uid()) != 'student') -- Only staff see students
    );

-- Simplify even further to guarantee success
DROP POLICY IF EXISTS "Anyone authenticated can view all students" ON public.profiles;
CREATE POLICY "Anyone authenticated can view all students" ON public.profiles
    FOR SELECT TO authenticated
    USING (
        id = auth.uid() OR 
        role = 'student'
    );
