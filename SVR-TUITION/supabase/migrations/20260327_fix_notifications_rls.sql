-- Fix permissions for notifications table
-- This script ensures the table exists and that tutors/admins can send alerts

-- 1. Ensure table exists (in case it wasn't created yet)
CREATE TABLE IF NOT EXISTS public.notifications (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES public.profiles(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    type TEXT, 
    link TEXT, 
    is_read BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- 2. Reset policies
ALTER TABLE public.notifications DISABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

-- 3. DROP old policies to prevent conflicts
DROP POLICY IF EXISTS "Users can view their own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Users can update their own notifications" ON public.notifications;
DROP POLICY IF EXISTS "Tutors and admins can insert notifications" ON public.notifications;
DROP POLICY IF EXISTS "Staff can insert notifications" ON public.notifications;

-- 4. NEW Policies using the non-recursive get_auth_role() function
-- Students can only see their own alerts
CREATE POLICY "Users view own notifications" ON public.notifications
    FOR SELECT TO authenticated
    USING (user_id = auth.uid());

-- Students can mark their own alerts as read
CREATE POLICY "Users update own notifications" ON public.notifications
    FOR UPDATE TO authenticated
    USING (user_id = auth.uid());

-- Tutors and Admins can INSERT notifications for any student
CREATE POLICY "Staff insert notifications" ON public.notifications
    FOR INSERT TO authenticated
    WITH CHECK (
        public.get_auth_role() IN ('admin', 'tutor')
    );
