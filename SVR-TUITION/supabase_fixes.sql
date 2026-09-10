-- Run this in Supabase SQL Editor to fix security warnings

-- ============================================
-- FIX 1: Drop Security Definer Views (3 errors)
-- ============================================
DROP VIEW IF EXISTS active_students;
DROP VIEW IF EXISTS active_tutors;
DROP VIEW IF EXISTS batches_with_counts;

-- Recreate views with SECURITY INVOKER (safer)
CREATE OR REPLACE VIEW active_students 
WITH (security_invoker = true) AS
SELECT * FROM profiles WHERE role = 'student' AND is_active = true;

CREATE OR REPLACE VIEW active_tutors 
WITH (security_invoker = true) AS
SELECT * FROM profiles WHERE role = 'tutor' AND is_active = true;

CREATE OR REPLACE VIEW batches_with_counts 
WITH (security_invoker = true) AS
SELECT 
    b.*,
    COUNT(DISTINCT e.student_id) as student_count,
    COUNT(DISTINCT bt.tutor_id) as tutor_count
FROM batches b
LEFT JOIN enrollments e ON b.id = e.batch_id AND e.is_active = true
LEFT JOIN batch_tutors bt ON b.id = bt.batch_id
WHERE b.is_active = true
GROUP BY b.id;

-- ============================================
-- FIX 2: Set search_path on functions (2 warnings)
-- ============================================
CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS TRIGGER 
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    INSERT INTO public.profiles (id, email, full_name, role)
    VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
        'student'
    )
    ON CONFLICT (id) DO NOTHING;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER 
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;

-- ============================================
-- FIX 3: Enable Realtime for messages
-- ============================================
DO $$
BEGIN
    ALTER PUBLICATION supabase_realtime ADD TABLE messages;
EXCEPTION
    WHEN duplicate_object THEN
        NULL;
END $$;

-- ============================================
-- FIX 4: Ensure profile RLS access for users
-- ============================================
-- Allow authenticated users to read their own profile
DROP POLICY IF EXISTS "Users can view own profile" ON profiles;
CREATE POLICY "Users can view own profile" ON profiles
    FOR SELECT USING (id = auth.uid());

-- Allow authenticated users to insert their own profile (for first login)
DROP POLICY IF EXISTS "Users can insert own profile" ON profiles;
CREATE POLICY "Users can insert own profile" ON profiles
    FOR INSERT WITH CHECK (id = auth.uid());

-- Ensure authenticated role has table privileges
GRANT SELECT, INSERT, UPDATE ON profiles TO authenticated;

-- ============================================
-- FIX 5: Remove recursive profile policies
-- ============================================
-- Drop policies that query profiles within profiles (causes recursion)
DROP POLICY IF EXISTS "Admins can view all profiles" ON profiles;
DROP POLICY IF EXISTS "Tutors can view own and student profiles" ON profiles;
DROP POLICY IF EXISTS "Admins can update any profile" ON profiles;
DROP POLICY IF EXISTS "Admins can insert profiles" ON profiles;

-- Recreate policies using JWT claims (no recursion)
-- NOTE: ensure you set role in auth.app_metadata or custom claim "role"
DROP POLICY IF EXISTS "Admins can view all profiles (jwt)" ON profiles;
CREATE POLICY "Admins can view all profiles (jwt)" ON profiles
    FOR SELECT USING (
        COALESCE(auth.jwt()->>'role', auth.jwt()->'app_metadata'->>'role') = 'admin'
    );

DROP POLICY IF EXISTS "Tutors can view own and student profiles (jwt)" ON profiles;
CREATE POLICY "Tutors can view own and student profiles (jwt)" ON profiles
    FOR SELECT USING (
        id = auth.uid()
        OR (
            COALESCE(auth.jwt()->>'role', auth.jwt()->'app_metadata'->>'role') = 'tutor'
            AND role = 'student'
        )
    );

DROP POLICY IF EXISTS "Admins can update any profile (jwt)" ON profiles;
CREATE POLICY "Admins can update any profile (jwt)" ON profiles
    FOR UPDATE USING (
        COALESCE(auth.jwt()->>'role', auth.jwt()->'app_metadata'->>'role') = 'admin'
    );

DROP POLICY IF EXISTS "Admins can insert profiles (jwt)" ON profiles;
CREATE POLICY "Admins can insert profiles (jwt)" ON profiles
    FOR INSERT WITH CHECK (
        COALESCE(auth.jwt()->>'role', auth.jwt()->'app_metadata'->>'role') = 'admin'
        OR auth.uid() = id
    );
