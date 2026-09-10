-- SVR Tuition Database Schema
-- Run this in Supabase SQL Editor to set up your database

-- Enable UUID extension
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- Create enum types
DO $$ BEGIN
    CREATE TYPE user_role AS ENUM ('admin', 'tutor', 'student', 'parent');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;
DO $$ BEGIN
    ALTER TYPE user_role ADD VALUE IF NOT EXISTS 'parent';
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE attendance_status AS ENUM ('present', 'absent', 'late');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE exam_category AS ENUM ('tuition', 'school');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE submission_status AS ENUM ('pending', 'submitted', 'reviewed', 'late');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

DO $$ BEGIN
    CREATE TYPE payment_status AS ENUM ('pending', 'paid', 'failed', 'refunded');
EXCEPTION
    WHEN duplicate_object THEN null;
END $$;

-- ============================================
-- PROFILES TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS profiles (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT UNIQUE NOT NULL,
    full_name TEXT,
    role user_role DEFAULT 'student' NOT NULL,
    is_active BOOLEAN DEFAULT true NOT NULL,
    phone TEXT,
    father_name TEXT,
    father_phone TEXT,
    mother_name TEXT,
    mother_phone TEXT,
    address TEXT,
    date_of_birth DATE,
    avatar_url TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

-- Index for faster role-based queries
CREATE INDEX IF NOT EXISTS idx_profiles_role ON profiles(role);
CREATE INDEX IF NOT EXISTS idx_profiles_is_active ON profiles(is_active);

-- ============================================
-- BATCHES TABLE (Phase 3)
-- ============================================
CREATE TABLE IF NOT EXISTS batches (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name TEXT NOT NULL,
    description TEXT,
    subject TEXT NOT NULL,
    capacity INTEGER DEFAULT 30,
    schedule JSONB, -- {"days": ["monday", "wednesday"], "time": "16:00-17:30"}
    is_active BOOLEAN DEFAULT true NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_batches_is_active ON batches(is_active);

-- ============================================
-- ENROLLMENTS TABLE (Phase 3)
-- ============================================
CREATE TABLE IF NOT EXISTS enrollments (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    enrolled_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    is_active BOOLEAN DEFAULT true NOT NULL,
    UNIQUE(student_id, batch_id)
);

CREATE INDEX IF NOT EXISTS idx_enrollments_student ON enrollments(student_id);
CREATE INDEX IF NOT EXISTS idx_enrollments_batch ON enrollments(batch_id);

-- ============================================
-- BATCH_TUTORS TABLE (Phase 3)
-- ============================================
CREATE TABLE IF NOT EXISTS batch_tutors (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    tutor_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    is_primary BOOLEAN DEFAULT false,
    assigned_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(batch_id, tutor_id)
);

CREATE INDEX IF NOT EXISTS idx_batch_tutors_batch ON batch_tutors(batch_id);
CREATE INDEX IF NOT EXISTS idx_batch_tutors_tutor ON batch_tutors(tutor_id);

-- ============================================
-- ATTENDANCE TABLE (Phase 4)
-- ============================================
CREATE TABLE IF NOT EXISTS attendance (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    date DATE NOT NULL,
    status attendance_status NOT NULL DEFAULT 'absent',
    marked_by UUID REFERENCES profiles(id),
    notes TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(student_id, batch_id, date)
);

CREATE INDEX IF NOT EXISTS idx_attendance_student ON attendance(student_id);
CREATE INDEX IF NOT EXISTS idx_attendance_batch ON attendance(batch_id);
CREATE INDEX IF NOT EXISTS idx_attendance_date ON attendance(date);

-- ============================================
-- TEST_PAPERS TABLE (Phase 5)
-- ============================================
CREATE TABLE IF NOT EXISTS test_papers (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    title TEXT NOT NULL,
    description TEXT,
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    file_url TEXT,
    file_name TEXT,
    test_type TEXT NOT NULL DEFAULT 'hometest' CHECK (test_type IN ('hometest', 'tuition')),
    test_date DATE,
    uploaded_by UUID REFERENCES profiles(id),
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_test_papers_batch ON test_papers(batch_id);
CREATE INDEX IF NOT EXISTS idx_test_papers_date ON test_papers(test_date);
CREATE INDEX IF NOT EXISTS idx_test_papers_type ON test_papers(test_type);

-- ============================================
-- TEST_SUBMISSIONS TABLE (Student test answer submissions)
-- ============================================
CREATE TABLE IF NOT EXISTS test_submissions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    test_paper_id UUID NOT NULL REFERENCES test_papers(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    file_url TEXT NOT NULL,
    file_name TEXT,
    submitted_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    grade TEXT,
    feedback TEXT,
    graded_by UUID REFERENCES profiles(id),
    graded_at TIMESTAMPTZ,
    UNIQUE(test_paper_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_test_submissions_paper ON test_submissions(test_paper_id);
CREATE INDEX IF NOT EXISTS idx_test_submissions_student ON test_submissions(student_id);

-- ============================================
-- EXAMS TABLE (Phase 5)
-- ============================================
CREATE TABLE IF NOT EXISTS exams (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    name TEXT NOT NULL,
    description TEXT,
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    category TEXT DEFAULT 'tuition',
    exam_date DATE NOT NULL,
    start_time TIME,
    end_time TIME,
    total_marks INTEGER DEFAULT 100,
    created_by UUID REFERENCES profiles(id),
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_exams_batch ON exams(batch_id);
CREATE INDEX IF NOT EXISTS idx_exams_category ON exams(category);
CREATE INDEX IF NOT EXISTS idx_exams_date ON exams(exam_date);

-- ============================================
-- MARKS TABLE (Phase 6)
-- ============================================
CREATE TABLE IF NOT EXISTS marks (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    exam_id UUID NOT NULL REFERENCES exams(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    score INTEGER NOT NULL,
    remarks TEXT,
    marksheet_url TEXT,
    marksheet_file_name TEXT,
    graded_by UUID REFERENCES profiles(id),
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(exam_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_marks_exam ON marks(exam_id);
CREATE INDEX IF NOT EXISTS idx_marks_student ON marks(student_id);

-- ============================================
-- HOMEWORK TABLE (Phase 7)
-- ============================================
CREATE TABLE IF NOT EXISTS homework (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    title TEXT NOT NULL,
    description TEXT,
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    student_id UUID REFERENCES profiles(id) ON DELETE CASCADE,
    due_date TIMESTAMPTZ,
    file_url TEXT,
    created_by UUID REFERENCES profiles(id),
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_homework_batch ON homework(batch_id);
CREATE INDEX IF NOT EXISTS idx_homework_student ON homework(student_id);
CREATE INDEX IF NOT EXISTS idx_homework_due_date ON homework(due_date);

-- ============================================
-- HOMEWORK_SUBMISSIONS TABLE (Phase 7)
-- ============================================
CREATE TABLE IF NOT EXISTS homework_submissions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    homework_id UUID NOT NULL REFERENCES homework(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    file_url TEXT,
    submitted_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    grade TEXT,
    feedback TEXT,
    graded_by UUID REFERENCES profiles(id),
    graded_at TIMESTAMPTZ,
    UNIQUE(homework_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_submissions_homework ON homework_submissions(homework_id);
CREATE INDEX IF NOT EXISTS idx_submissions_student ON homework_submissions(student_id);

-- ============================================
-- MESSAGES TABLE (Phase 8)
-- ============================================
CREATE TABLE IF NOT EXISTS messages (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    sender_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    receiver_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    batch_id UUID REFERENCES batches(id) ON DELETE CASCADE,
    text TEXT,
    attachment_url TEXT,
    attachment_name TEXT,
    is_read BOOLEAN DEFAULT false,
    is_muted BOOLEAN DEFAULT false,
    muted_by UUID REFERENCES profiles(id),
    muted_at TIMESTAMPTZ,
    is_flagged BOOLEAN DEFAULT false,
    flagged_reason TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_messages_sender ON messages(sender_id);
CREATE INDEX IF NOT EXISTS idx_messages_receiver ON messages(receiver_id);
CREATE INDEX IF NOT EXISTS idx_messages_batch ON messages(batch_id);
CREATE INDEX IF NOT EXISTS idx_messages_created ON messages(created_at DESC);

-- ============================================
-- PARENT_STUDENT TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS parent_student (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    parent_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    relationship TEXT DEFAULT 'parent',
    is_primary BOOLEAN DEFAULT false,
    can_receive_notifications BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(parent_id, student_id)
);

CREATE INDEX IF NOT EXISTS idx_parent_student_parent ON parent_student(parent_id);
CREATE INDEX IF NOT EXISTS idx_parent_student_student ON parent_student(student_id);

-- ============================================
-- PAYMENTS TABLE (Phase 9)
-- ============================================
CREATE TABLE IF NOT EXISTS payments (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    amount INTEGER NOT NULL, -- Amount in paise/cents
    currency TEXT DEFAULT 'INR',
    stripe_payment_id TEXT,
    stripe_session_id TEXT,
    payment_method TEXT DEFAULT 'cash',
    transaction_id TEXT,
    paid_by UUID REFERENCES profiles(id),
    reference_id TEXT,
    verified_by UUID REFERENCES profiles(id),
    verified_at TIMESTAMPTZ,
    notes TEXT,
    status payment_status DEFAULT 'pending',
    description TEXT,
    month INTEGER, -- For monthly fees: 1-12
    year INTEGER,
    due_date DATE,
    paid_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_payments_student ON payments(student_id);
CREATE INDEX IF NOT EXISTS idx_payments_status ON payments(status);
CREATE INDEX IF NOT EXISTS idx_payments_month_year ON payments(year, month);

-- ============================================
-- PUSH_SUBSCRIPTIONS TABLE (Multi-Device)
-- ============================================
CREATE TABLE IF NOT EXISTS push_subscriptions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    endpoint TEXT NOT NULL UNIQUE,
    p256dh TEXT,
    auth TEXT,
    expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_push_subscriptions_user ON push_subscriptions(user_id);

-- ============================================
-- NOTIFICATIONS TABLE
-- ============================================
CREATE TABLE IF NOT EXISTS notifications (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    sender_id UUID REFERENCES profiles(id) ON DELETE SET NULL,
    sender_name TEXT,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    type TEXT DEFAULT 'announcement' CHECK (type IN ('announcement', 'homework', 'test', 'payment', 'class', 'system')),
    priority TEXT DEFAULT 'normal' CHECK (priority IN ('low', 'normal', 'high')),
    related_id UUID,
    is_read BOOLEAN DEFAULT false,
    read BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications(user_id);
CREATE INDEX IF NOT EXISTS idx_notifications_unread_is_read ON notifications(user_id, is_read) WHERE is_read = false;
CREATE INDEX IF NOT EXISTS idx_notifications_unread_read ON notifications(user_id, read) WHERE read = false;
CREATE INDEX IF NOT EXISTS idx_notifications_created ON notifications(created_at DESC);

-- ============================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================

-- Enable RLS on all tables
ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE batch_tutors ENABLE ROW LEVEL SECURITY;
ALTER TABLE attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE test_papers ENABLE ROW LEVEL SECURITY;
ALTER TABLE test_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE exams ENABLE ROW LEVEL SECURITY;
ALTER TABLE marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE homework ENABLE ROW LEVEL SECURITY;
ALTER TABLE homework_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE payments ENABLE ROW LEVEL SECURITY;

-- ============================================
-- PROFILES POLICIES
-- ============================================
DROP POLICY IF EXISTS "Admins can view all profiles" ON profiles;
DROP POLICY IF EXISTS "Tutors can view own and student profiles" ON profiles;
DROP POLICY IF EXISTS "Students can view own profile" ON profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON profiles;
DROP POLICY IF EXISTS "Admins can update any profile" ON profiles;
DROP POLICY IF EXISTS "Admins can insert profiles" ON profiles;

CREATE OR REPLACE FUNCTION public.get_auth_role()
RETURNS user_role AS $$
    SELECT p.role
    FROM public.profiles p
    WHERE p.id = (select auth.uid())
    LIMIT 1;
$$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp;

ALTER FUNCTION public.get_auth_role() OWNER TO postgres;

REVOKE ALL ON FUNCTION public.get_auth_role() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_auth_role() TO authenticated;

DROP POLICY IF EXISTS "Profiles select own" ON profiles;
CREATE POLICY "Profiles select own" ON profiles
    FOR SELECT TO authenticated
    USING (id = (select auth.uid()));

DROP POLICY IF EXISTS "Profiles select students for staff" ON profiles;
CREATE POLICY "Profiles select students for staff" ON profiles
    FOR SELECT TO authenticated
    USING (
        role = 'student'
        AND (SELECT public.get_auth_role()) IN ('admin', 'tutor')
    );

DROP POLICY IF EXISTS "Profiles select all for admin" ON profiles;
CREATE POLICY "Profiles select all for admin" ON profiles
    FOR SELECT TO authenticated
    USING ((SELECT public.get_auth_role()) = 'admin');

DROP POLICY IF EXISTS "Profiles update own" ON profiles;
CREATE POLICY "Profiles update own" ON profiles
    FOR UPDATE TO authenticated
    USING (id = (select auth.uid()))
    WITH CHECK (id = (select auth.uid()));

DROP POLICY IF EXISTS "Profiles update all for admin" ON profiles;
CREATE POLICY "Profiles update all for admin" ON profiles
    FOR UPDATE TO authenticated
    USING ((SELECT public.get_auth_role()) = 'admin')
    WITH CHECK ((SELECT public.get_auth_role()) = 'admin');

DROP POLICY IF EXISTS "Profiles insert self or admin" ON profiles;
CREATE POLICY "Profiles insert self or admin" ON profiles
    FOR INSERT TO authenticated
    WITH CHECK (
        (select auth.uid()) = id
        OR (SELECT public.get_auth_role()) = 'admin'
    );

DROP POLICY IF EXISTS "Profiles delete admin only" ON profiles;
CREATE POLICY "Profiles delete admin only" ON profiles
    FOR DELETE TO authenticated
    USING ((SELECT public.get_auth_role()) = 'admin');

-- ============================================
-- BATCHES POLICIES
-- ============================================
DROP POLICY IF EXISTS "Anyone can view active batches" ON batches;
CREATE POLICY "Anyone can view active batches" ON batches
    FOR SELECT USING (is_active = true OR 
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin'));

DROP POLICY IF EXISTS "Admins can manage batches" ON batches;
CREATE POLICY "Admins can manage batches" ON batches
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- ============================================
-- ENROLLMENTS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view relevant enrollments" ON enrollments;
CREATE POLICY "Users can view relevant enrollments" ON enrollments
    FOR SELECT USING (
        student_id = (select auth.uid()) OR
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

DROP POLICY IF EXISTS "Admins can manage enrollments" ON enrollments;
CREATE POLICY "Admins can manage enrollments" ON enrollments
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- ============================================
-- BATCH_TUTORS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view batch tutors" ON batch_tutors;
CREATE POLICY "Users can view batch tutors" ON batch_tutors
    FOR SELECT USING (true);

DROP POLICY IF EXISTS "Admins can manage batch tutors" ON batch_tutors;
CREATE POLICY "Admins can manage batch tutors" ON batch_tutors
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- ============================================
-- ATTENDANCE POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view relevant attendance" ON attendance;
CREATE POLICY "Users can view relevant attendance" ON attendance
    FOR SELECT USING (
        student_id = (select auth.uid()) OR
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

DROP POLICY IF EXISTS "Tutors and admins can manage attendance" ON attendance;
CREATE POLICY "Tutors and admins can manage attendance" ON attendance
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- ============================================
-- TEST_PAPERS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view test papers" ON test_papers;
CREATE POLICY "Users can view test papers" ON test_papers
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor')) OR
        EXISTS (SELECT 1 FROM enrollments WHERE student_id = (select auth.uid()) AND batch_id = test_papers.batch_id)
    );

DROP POLICY IF EXISTS "Tutors and admins can manage test papers" ON test_papers;
CREATE POLICY "Tutors and admins can manage test papers" ON test_papers
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- ============================================
-- EXAMS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view exams" ON exams;
CREATE POLICY "Users can view exams" ON exams
    FOR SELECT USING (true);

DROP POLICY IF EXISTS "Tutors and admins can manage exams" ON exams;
CREATE POLICY "Tutors and admins can manage exams" ON exams
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- ============================================
-- MARKS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view relevant marks" ON marks;
CREATE POLICY "Users can view relevant marks" ON marks
    FOR SELECT USING (
        student_id = (select auth.uid()) OR
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

DROP POLICY IF EXISTS "Tutors and admins can manage marks" ON marks;
CREATE POLICY "Tutors and admins can manage marks" ON marks
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- ============================================
-- HOMEWORK POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view homework" ON homework;
CREATE POLICY "Users can view homework" ON homework
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor')) OR
        (
            student_id IS NULL AND
            EXISTS (
                SELECT 1
                FROM enrollments
                WHERE student_id = (select auth.uid())
                  AND batch_id = homework.batch_id
                  AND is_active = true
            )
        ) OR
        student_id = (select auth.uid())
    );

DROP POLICY IF EXISTS "Tutors and admins can manage homework" ON homework;
CREATE POLICY "Tutors and admins can manage homework" ON homework
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- ============================================
-- HOMEWORK_SUBMISSIONS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view relevant submissions" ON homework_submissions;
CREATE POLICY "Users can view relevant submissions" ON homework_submissions
    FOR SELECT USING (
        student_id = (select auth.uid()) OR
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

DROP POLICY IF EXISTS "Students can submit homework" ON homework_submissions;
CREATE POLICY "Students can submit homework" ON homework_submissions
    FOR INSERT WITH CHECK (student_id = (select auth.uid()));

DROP POLICY IF EXISTS "Students can update own submissions" ON homework_submissions;
CREATE POLICY "Students can update own submissions" ON homework_submissions
    FOR UPDATE USING (student_id = (select auth.uid()));

DROP POLICY IF EXISTS "Tutors and admins can manage submissions" ON homework_submissions;
CREATE POLICY "Tutors and admins can manage submissions" ON homework_submissions
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- ============================================
-- MESSAGES POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view own messages" ON messages;
CREATE POLICY "Users can view own messages" ON messages
    FOR SELECT USING (sender_id = (select auth.uid()) OR receiver_id = (select auth.uid()));

DROP POLICY IF EXISTS "Users can send messages" ON messages;
CREATE POLICY "Users can send messages" ON messages
    FOR INSERT WITH CHECK (sender_id = (select auth.uid()));

DROP POLICY IF EXISTS "Users can update own messages" ON messages;
CREATE POLICY "Users can update own messages" ON messages
    FOR UPDATE USING (sender_id = (select auth.uid()) OR receiver_id = (select auth.uid()));

-- ============================================
-- PAYMENTS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Users can view relevant payments" ON payments;
CREATE POLICY "Users can view relevant payments" ON payments
    FOR SELECT USING (
        student_id = (select auth.uid()) OR
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

DROP POLICY IF EXISTS "Admins can manage payments" ON payments;
CREATE POLICY "Admins can manage payments" ON payments
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- ============================================
-- PARENT_STUDENT POLICIES
-- ============================================
ALTER TABLE parent_student ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Parents can view their linked students" ON parent_student;
CREATE POLICY "Parents can view their linked students" ON parent_student
    FOR SELECT USING (parent_id = (select auth.uid()) OR student_id = (select auth.uid()));

DROP POLICY IF EXISTS "Admins can manage parent-student links" ON parent_student;
CREATE POLICY "Admins can manage parent-student links" ON parent_student
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- ============================================
-- PUSH_SUBSCRIPTIONS POLICIES
-- ============================================
ALTER TABLE push_subscriptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can manage own push subscriptions" ON push_subscriptions;
CREATE POLICY "Users can manage own push subscriptions" ON push_subscriptions
    FOR ALL USING (user_id = (select auth.uid()))
    WITH CHECK (user_id = (select auth.uid()));

DROP POLICY IF EXISTS "Service role can manage push subscriptions" ON push_subscriptions;
CREATE POLICY "Service role can manage push subscriptions" ON push_subscriptions
    FOR ALL USING (auth.role() = 'service_role');

-- ============================================
-- NOTIFICATIONS POLICIES
-- ============================================
ALTER TABLE notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own notifications" ON notifications;
CREATE POLICY "Users can view own notifications" ON notifications
    FOR SELECT USING (user_id = (select auth.uid()));

DROP POLICY IF EXISTS "Users can update own notifications" ON notifications;
CREATE POLICY "Users can update own notifications" ON notifications
    FOR UPDATE USING (user_id = (select auth.uid()))
    WITH CHECK (user_id = (select auth.uid()));

DROP POLICY IF EXISTS "Tutors and admins can insert notifications" ON notifications;
CREATE POLICY "Tutors and admins can insert notifications" ON notifications
    FOR INSERT WITH CHECK (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor')) OR
        auth.role() = 'service_role'
    );

-- ============================================
-- FUNCTIONS
-- ============================================

-- Function: Handle new user signup
CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO public.profiles (
        id, 
        email, 
        full_name, 
        role,
        phone,
        father_name,
        father_phone,
        mother_name,
        mother_phone,
        address,
        date_of_birth
    )
    VALUES (
        NEW.id,
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
        COALESCE((NEW.raw_user_meta_data->>'role')::user_role, 'student'),
        NEW.raw_user_meta_data->>'phone',
        NEW.raw_user_meta_data->>'father_name',
        NEW.raw_user_meta_data->>'father_phone',
        NEW.raw_user_meta_data->>'mother_name',
        NEW.raw_user_meta_data->>'mother_phone',
        NEW.raw_user_meta_data->>'address',
        (NEW.raw_user_meta_data->>'date_of_birth')::DATE
    )
    ON CONFLICT (id) DO UPDATE SET
        email = EXCLUDED.email,
        full_name = EXCLUDED.full_name,
        phone = EXCLUDED.phone,
        father_name = EXCLUDED.father_name,
        father_phone = EXCLUDED.father_phone,
        mother_name = EXCLUDED.mother_name,
        mother_phone = EXCLUDED.mother_phone,
        address = EXCLUDED.address,
        date_of_birth = EXCLUDED.date_of_birth,
        updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Trigger to create profile on user signup
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION handle_new_user();

-- Function: Update timestamp
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Triggers for updated_at
DROP TRIGGER IF EXISTS update_profiles_updated_at ON profiles;
CREATE TRIGGER update_profiles_updated_at
    BEFORE UPDATE ON profiles
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

DROP TRIGGER IF EXISTS update_batches_updated_at ON batches;
CREATE TRIGGER update_batches_updated_at
    BEFORE UPDATE ON batches
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

DROP TRIGGER IF EXISTS update_exams_updated_at ON exams;
CREATE TRIGGER update_exams_updated_at
    BEFORE UPDATE ON exams
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

DROP TRIGGER IF EXISTS update_marks_updated_at ON marks;
CREATE TRIGGER update_marks_updated_at
    BEFORE UPDATE ON marks
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

DROP TRIGGER IF EXISTS update_homework_updated_at ON homework;
CREATE TRIGGER update_homework_updated_at
    BEFORE UPDATE ON homework
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

DROP TRIGGER IF EXISTS update_payments_updated_at ON payments;
CREATE TRIGGER update_payments_updated_at
    BEFORE UPDATE ON payments
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- ============================================
-- TEST_SUBMISSIONS POLICIES
-- ============================================
DROP POLICY IF EXISTS "Students can view own test submissions" ON test_submissions;
CREATE POLICY "Students can view own test submissions" ON test_submissions
    FOR SELECT USING (student_id = (select auth.uid()));

DROP POLICY IF EXISTS "Students can insert own test submissions" ON test_submissions;
CREATE POLICY "Students can insert own test submissions" ON test_submissions
    FOR INSERT WITH CHECK (student_id = (select auth.uid()));

DROP POLICY IF EXISTS "Students can update own test submissions" ON test_submissions;
CREATE POLICY "Students can update own test submissions" ON test_submissions
    FOR UPDATE USING (student_id = (select auth.uid()) AND grade IS NULL);

DROP POLICY IF EXISTS "Tutors can view batch test submissions" ON test_submissions;
DROP POLICY IF EXISTS "Tutors can view test submissions" ON test_submissions;
CREATE POLICY "Tutors can view test submissions" ON test_submissions
    FOR SELECT USING (
        EXISTS (
            SELECT 1 FROM test_papers tp
            LEFT JOIN batch_tutors bt ON bt.batch_id = tp.batch_id
            WHERE tp.id = test_submissions.test_paper_id
            AND (
                bt.tutor_id = (select auth.uid())
                OR tp.uploaded_by = (select auth.uid())
            )
        )
    );

DROP POLICY IF EXISTS "Tutors can grade test submissions" ON test_submissions;
CREATE POLICY "Tutors can grade test submissions" ON test_submissions
    FOR UPDATE USING (
        EXISTS (
            SELECT 1 FROM test_papers tp
            LEFT JOIN batch_tutors bt ON bt.batch_id = tp.batch_id
            WHERE tp.id = test_submissions.test_paper_id
            AND (
                bt.tutor_id = (select auth.uid())
                OR tp.uploaded_by = (select auth.uid())
            )
        )
    );

DROP POLICY IF EXISTS "Admins can manage all test submissions" ON test_submissions;
CREATE POLICY "Admins can manage all test submissions" ON test_submissions
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- ============================================
-- STORAGE BUCKETS
-- ============================================
-- Note: Run these commands in Supabase Dashboard > Storage
-- 
-- Create buckets:
-- 1. test-papers (for tutor-uploaded test papers)
-- 2. test-submissions (for student answer uploads)
-- 3. homework-attachments (for homework files)
-- 4. homework-submissions (for student homework uploads)
-- 5. chat-attachments (for chat file uploads)
--
-- Storage policies for test-submissions bucket:
-- Allow authenticated users to upload to their own folder
-- Allow tutors to view submissions for their batches

-- ============================================
-- HELPFUL VIEWS
-- ============================================

-- View for active students
CREATE OR REPLACE VIEW active_students WITH (security_invoker=on) AS
SELECT * FROM profiles WHERE role = 'student' AND is_active = true;

-- View for active tutors
CREATE OR REPLACE VIEW active_tutors WITH (security_invoker=on) AS
SELECT * FROM profiles WHERE role = 'tutor' AND is_active = true;

-- View for active batches with enrollment count
CREATE OR REPLACE VIEW batches_with_counts WITH (security_invoker=on) AS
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
-- AUDIT & MAINTENANCE TABLES (Feature 4: Database Administration & Safety)
-- ============================================

-- Table: offline_queue_sync_logs (Audit trail of offline sync attempts)
CREATE TABLE IF NOT EXISTS public.offline_queue_sync_logs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    sync_tag TEXT NOT NULL,
    request_url TEXT NOT NULL,
    request_method TEXT NOT NULL DEFAULT 'POST',
    request_body TEXT,
    retry_count INTEGER DEFAULT 0,
    error_message TEXT,
    response_status INTEGER,
    synced BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    synced_at TIMESTAMPTZ,
    dead_lettered BOOLEAN DEFAULT FALSE,
    notes TEXT
);

CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_created_at 
    ON public.offline_queue_sync_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_user 
    ON public.offline_queue_sync_logs(user_id);
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_synced 
    ON public.offline_queue_sync_logs(synced);
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_dead_lettered 
    ON public.offline_queue_sync_logs(dead_lettered);

ALTER TABLE public.offline_queue_sync_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own sync logs" ON public.offline_queue_sync_logs;
CREATE POLICY "Users can view own sync logs" ON public.offline_queue_sync_logs
    FOR SELECT USING (
        user_id = (select auth.uid()) OR
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

DROP POLICY IF EXISTS "Admins can manage sync logs" ON public.offline_queue_sync_logs;
CREATE POLICY "Admins can manage sync logs" ON public.offline_queue_sync_logs
    FOR ALL USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- Table: database_maintenance_log (Log of all maintenance tasks)
CREATE TABLE IF NOT EXISTS public.database_maintenance_log (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    task_name TEXT NOT NULL,
    records_affected INTEGER DEFAULT 0,
    execution_time_ms INTEGER,
    status TEXT NOT NULL DEFAULT 'pending',
    error_message TEXT,
    started_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    completed_at TIMESTAMPTZ,
    notes TEXT
);

CREATE INDEX IF NOT EXISTS idx_maintenance_log_task 
    ON public.database_maintenance_log(task_name);
CREATE INDEX IF NOT EXISTS idx_maintenance_log_started 
    ON public.database_maintenance_log(started_at DESC);
CREATE INDEX IF NOT EXISTS idx_maintenance_log_status 
    ON public.database_maintenance_log(status);

ALTER TABLE public.database_maintenance_log ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Admins can view maintenance logs" ON public.database_maintenance_log;
CREATE POLICY "Admins can view maintenance logs" ON public.database_maintenance_log
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

DROP POLICY IF EXISTS "System can insert maintenance logs" ON public.database_maintenance_log;
CREATE POLICY "System can insert maintenance logs" ON public.database_maintenance_log
    FOR INSERT WITH CHECK (true);

-- ============================================
-- STORAGE BUCKETS (Run separately in Supabase Dashboard)
-- ============================================
-- Create these buckets in Supabase Storage:
-- 1. test-papers (for test paper PDFs)
-- 2. homework (for homework files)
-- 3. submissions (for student submissions)
-- 4. chat-attachments (for chat attachments)
-- 5. avatars (for user profile pictures)

-- ============================================
-- TUITION TIMINGS TABLE (Daily Morning & Evening Sessions)
-- ============================================
CREATE TABLE IF NOT EXISTS public.tuition_timings (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE,
    date DATE NOT NULL,
    morning_start_time TEXT,
    morning_end_time TEXT,
    morning_active BOOLEAN DEFAULT true NOT NULL,
    morning_notes TEXT,
    evening_start_time TEXT,
    evening_end_time TEXT,
    evening_active BOOLEAN DEFAULT true NOT NULL,
    evening_notes TEXT,
    is_holiday BOOLEAN DEFAULT false NOT NULL,
    holiday_reason TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    
    CONSTRAINT check_morning_start_time CHECK (morning_start_time IS NULL OR morning_start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_morning_end_time CHECK (morning_end_time IS NULL OR morning_end_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_evening_start_time CHECK (evening_start_time IS NULL OR evening_start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_evening_end_time CHECK (evening_end_time IS NULL OR evening_end_time ~ '^[0-2][0-9]:[0-5][0-9]$')
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_tuition_timings_batch_date_unique 
    ON public.tuition_timings(batch_id, date) 
    WHERE batch_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_tuition_timings_general_date_unique 
    ON public.tuition_timings(date) 
    WHERE batch_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_tuition_timings_date ON public.tuition_timings(date);
CREATE INDEX IF NOT EXISTS idx_tuition_timings_batch ON public.tuition_timings(batch_id);

ALTER TABLE public.tuition_timings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated users can view tuition timings" ON public.tuition_timings;
CREATE POLICY "Authenticated users can view tuition timings" ON public.tuition_timings
    FOR SELECT USING (auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Admins can manage all tuition timings" ON public.tuition_timings;
CREATE POLICY "Admins can manage all tuition timings" ON public.tuition_timings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

DROP POLICY IF EXISTS "Tutors can manage tuition timings" ON public.tuition_timings;
CREATE POLICY "Tutors can manage tuition timings" ON public.tuition_timings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

CREATE OR REPLACE FUNCTION public.handle_tuition_timings_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_tuition_timings_updated_at ON public.tuition_timings;
CREATE TRIGGER trg_tuition_timings_updated_at
    BEFORE UPDATE ON public.tuition_timings
    FOR EACH ROW
    EXECUTE FUNCTION public.handle_tuition_timings_updated_at();


