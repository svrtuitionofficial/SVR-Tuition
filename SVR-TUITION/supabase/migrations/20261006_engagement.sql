-- v4.0 Engagement: streaks & reward points (S10), marketing kit (A8: toppers page consent, referrals, Google review
-- requests, app_settings) and certificates (A9). Idempotent. Apply via Supabase SQL Editor.
-- Requires: 20260920_mobile_parity_fixes.sql (is_parent_of), 20260912_quizzes_doubts.sql (quizzes),
--           20261002_student_achievements.sql (optional: streak milestones are also recorded as achievements).
--
-- Points are awarded SERVER-SIDE ONLY: triggers on attendance / homework_submissions / quiz_submissions / marks and
-- the RPCs below. Clients can read their own ledger but never write it. Every award is idempotent through
-- UNIQUE (student_id, reason, ref_id), so a re-saved register or a re-graded quiz never pays twice.
--
--   attendance present          +2   (ref = attendance row; removed again if the register is corrected to absent/late)
--   homework submitted on time  +5   (ref = homework; on time = submitted on or before the due date, IST)
--   quiz submitted              +2 / +5 (>=50%) / +7 (>=75%) / +10 (>=90%)   (ref = quiz)
--   test mark >= 90%            +10  (ref = exam; removed if the mark is corrected below 90%)
--   daily app activity          +1   (record_daily_activity(), once per IST day; also keeps the streak)
--   streak milestones           +20 (7 days) / +50 (30) / +150 (100)
--   weekly challenge completed  admin-defined bonus
--   referral                    +100 to the referrer, +25 welcome bonus to the new student

-- ============================================================================================================
-- 0. Who may read a student's engagement data: the student, a linked parent, a tutor of one of their batches, admin.
-- ============================================================================================================
CREATE OR REPLACE FUNCTION public.engagement_can_view(p_student UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
    SELECT p_student IS NOT NULL AND (
        p_student = (select auth.uid())
        OR COALESCE(public.get_auth_role()::text = 'admin', false)
        OR EXISTS (SELECT 1 FROM public.parent_student ps WHERE ps.parent_id = (select auth.uid()) AND ps.student_id = p_student)
        OR EXISTS (
            SELECT 1 FROM public.enrollments e JOIN public.batch_tutors bt ON bt.batch_id = e.batch_id
             WHERE e.student_id = p_student AND e.is_active AND bt.tutor_id = (select auth.uid())
        )
    );
$$;
REVOKE ALL ON FUNCTION public.engagement_can_view(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.engagement_can_view(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.engagement_is_admin()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT COALESCE(public.get_auth_role()::text = 'admin', false); $$;
REVOKE ALL ON FUNCTION public.engagement_is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.engagement_is_admin() TO authenticated;

-- ============================================================================================================
-- 1. TABLES
-- ============================================================================================================
CREATE TABLE IF NOT EXISTS public.points_ledger (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    points INTEGER NOT NULL CHECK (points <> 0 AND points BETWEEN -100000 AND 100000),
    reason TEXT NOT NULL CHECK (reason IN ('attendance', 'homework', 'quiz', 'marks', 'daily', 'streak_bonus', 'challenge',
                                           'redeem', 'refund', 'manual', 'referral')),
    -- What the points are for (attendance id, homework id, IST date, redemption id ...). Unique per reason.
    ref_id TEXT NOT NULL DEFAULT '',
    note TEXT CHECK (note IS NULL OR length(note) <= 200),
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (student_id, reason, ref_id)
);
CREATE INDEX IF NOT EXISTS idx_points_ledger_student_created ON public.points_ledger(student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_points_ledger_created ON public.points_ledger(created_at DESC);

CREATE TABLE IF NOT EXISTS public.student_streaks (
    student_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    current_streak INTEGER NOT NULL DEFAULT 0 CHECK (current_streak >= 0),
    longest_streak INTEGER NOT NULL DEFAULT 0 CHECK (longest_streak >= 0),
    last_active_date DATE,
    -- One free freeze per IST week (Monday start). It bridges ONE missed day automatically.
    freeze_tokens INTEGER NOT NULL DEFAULT 1 CHECK (freeze_tokens BETWEEN 0 AND 5),
    freeze_week DATE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.student_activity_days (
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    day DATE NOT NULL,
    frozen BOOLEAN NOT NULL DEFAULT false, -- a missed day bridged by a freeze token
    PRIMARY KEY (student_id, day)
);

CREATE TABLE IF NOT EXISTS public.weekly_challenges (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 3 AND 80),
    description TEXT CHECK (description IS NULL OR length(description) <= 300),
    -- homework_all: every homework due this week submitted | attendance_all: no absence and >= target classes
    -- quiz_count: >= target quizzes submitted | active_days: >= target active days | points_earned: >= target points
    kind TEXT NOT NULL CHECK (kind IN ('homework_all', 'attendance_all', 'quiz_count', 'active_days', 'points_earned')),
    target INTEGER NOT NULL DEFAULT 1 CHECK (target BETWEEN 1 AND 1000),
    bonus_points INTEGER NOT NULL CHECK (bonus_points BETWEEN 1 AND 1000),
    batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE, -- NULL = every student
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.reward_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL CHECK (length(trim(name)) BETWEEN 2 AND 80),
    description TEXT CHECK (description IS NULL OR length(description) <= 300),
    image_url TEXT CHECK (image_url IS NULL OR image_url ~* '^https://'),
    cost_points INTEGER NOT NULL CHECK (cost_points BETWEEN 1 AND 100000),
    stock INTEGER CHECK (stock IS NULL OR stock >= 0), -- NULL = unlimited
    is_active BOOLEAN NOT NULL DEFAULT true,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.reward_redemptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    item_id UUID REFERENCES public.reward_items(id) ON DELETE SET NULL,
    item_name TEXT NOT NULL,
    cost_points INTEGER NOT NULL CHECK (cost_points > 0),
    status TEXT NOT NULL DEFAULT 'requested' CHECK (status IN ('requested', 'approved', 'fulfilled', 'rejected', 'cancelled')),
    note TEXT CHECK (note IS NULL OR length(note) <= 200),
    decided_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    decided_at TIMESTAMPTZ,
    fulfilled_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_reward_redemptions_student ON public.reward_redemptions(student_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reward_redemptions_status ON public.reward_redemptions(status, created_at);

-- Small key-value store for admin settings (google_review_link, ...).
CREATE TABLE IF NOT EXISTS public.app_settings (
    key TEXT PRIMARY KEY CHECK (key ~ '^[a-z0-9_.-]{1,64}$'),
    value TEXT CHECK (value IS NULL OR length(value) <= 2000),
    updated_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Family consent for the public toppers page (recorded by the admin).
CREATE TABLE IF NOT EXISTS public.marketing_consents (
    student_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
    show_on_toppers BOOLEAN NOT NULL DEFAULT false,
    show_photo BOOLEAN NOT NULL DEFAULT false,
    updated_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.referral_codes (
    code TEXT PRIMARY KEY CHECK (code ~ '^[A-Z0-9]{6}$'),
    owner_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    uses INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.referral_uses (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code TEXT NOT NULL REFERENCES public.referral_codes(code) ON DELETE CASCADE,
    referrer_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    new_student_id UUID NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
    rewarded_student_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    points INTEGER NOT NULL DEFAULT 0,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_referral_uses_referrer ON public.referral_uses(referrer_id);

-- Google review asks the admin sent (so the same family is not asked again within 90 days).
CREATE TABLE IF NOT EXISTS public.review_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    channel TEXT NOT NULL CHECK (channel IN ('whatsapp', 'push')),
    created_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_review_requests_student ON public.review_requests(student_id, created_at DESC);

CREATE SEQUENCE IF NOT EXISTS public.certificate_number_seq;
CREATE TABLE IF NOT EXISTS public.certificates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    number TEXT NOT NULL UNIQUE DEFAULT ('SVR-' || to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY') || '-'
                                         || lpad(nextval('public.certificate_number_seq')::text, 5, '0')),
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    student_name TEXT NOT NULL CHECK (length(trim(student_name)) BETWEEN 1 AND 120), -- as printed
    type TEXT NOT NULL CHECK (type IN ('completion', 'achievement', 'topper', 'participation')),
    title TEXT NOT NULL CHECK (length(trim(title)) BETWEEN 3 AND 120),
    description TEXT CHECK (description IS NULL OR length(description) <= 300),
    issued_on DATE NOT NULL DEFAULT (now() AT TIME ZONE 'Asia/Kolkata')::date,
    issued_by UUID DEFAULT auth.uid() REFERENCES public.profiles(id) ON DELETE SET NULL,
    revoked BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_certificates_student ON public.certificates(student_id);
CREATE INDEX IF NOT EXISTS idx_certificates_created ON public.certificates(created_at DESC);

-- ============================================================================================================
-- 2. RLS
-- ============================================================================================================
ALTER TABLE public.points_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_streaks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_activity_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.weekly_challenges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reward_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reward_redemptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.marketing_consents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.referral_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.referral_uses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.review_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.certificates ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "View points ledger" ON public.points_ledger;
CREATE POLICY "View points ledger" ON public.points_ledger FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "View streaks" ON public.student_streaks;
CREATE POLICY "View streaks" ON public.student_streaks FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "View activity days" ON public.student_activity_days;
CREATE POLICY "View activity days" ON public.student_activity_days FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "View challenges" ON public.weekly_challenges;
CREATE POLICY "View challenges" ON public.weekly_challenges FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage challenges" ON public.weekly_challenges;
CREATE POLICY "Admins manage challenges" ON public.weekly_challenges FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View reward items" ON public.reward_items;
CREATE POLICY "View reward items" ON public.reward_items FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS "Admins manage reward items" ON public.reward_items;
CREATE POLICY "Admins manage reward items" ON public.reward_items FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View redemptions" ON public.reward_redemptions;
CREATE POLICY "View redemptions" ON public.reward_redemptions FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));

DROP POLICY IF EXISTS "Admins manage app settings" ON public.app_settings;
CREATE POLICY "Admins manage app settings" ON public.app_settings FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View marketing consent" ON public.marketing_consents;
CREATE POLICY "View marketing consent" ON public.marketing_consents FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));
DROP POLICY IF EXISTS "Admins manage marketing consent" ON public.marketing_consents;
CREATE POLICY "Admins manage marketing consent" ON public.marketing_consents FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View own referral code" ON public.referral_codes;
CREATE POLICY "View own referral code" ON public.referral_codes FOR SELECT TO authenticated
    USING (owner_id = (select auth.uid()) OR public.engagement_is_admin());

DROP POLICY IF EXISTS "View referral uses" ON public.referral_uses;
CREATE POLICY "View referral uses" ON public.referral_uses FOR SELECT TO authenticated
    USING (referrer_id = (select auth.uid()) OR public.engagement_is_admin());

DROP POLICY IF EXISTS "Admins manage review requests" ON public.review_requests;
CREATE POLICY "Admins manage review requests" ON public.review_requests FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

DROP POLICY IF EXISTS "View certificates" ON public.certificates;
CREATE POLICY "View certificates" ON public.certificates FOR SELECT TO authenticated USING (public.engagement_can_view(student_id));
DROP POLICY IF EXISTS "Admins manage certificates" ON public.certificates;
CREATE POLICY "Admins manage certificates" ON public.certificates FOR ALL TO authenticated
    USING (public.engagement_is_admin()) WITH CHECK (public.engagement_is_admin());

-- Explicit privileges (Supabase's default ACL grants anon/authenticated everything on new tables).
REVOKE ALL ON public.points_ledger, public.student_streaks, public.student_activity_days, public.weekly_challenges,
    public.reward_items, public.reward_redemptions, public.app_settings, public.marketing_consents, public.referral_codes,
    public.referral_uses, public.review_requests, public.certificates FROM anon, authenticated;
GRANT SELECT ON public.points_ledger, public.student_streaks, public.student_activity_days, public.reward_redemptions,
    public.referral_codes, public.referral_uses TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.weekly_challenges, public.reward_items, public.app_settings,
    public.marketing_consents, public.review_requests TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.certificates TO authenticated;
GRANT USAGE ON SEQUENCE public.certificate_number_seq TO authenticated;

-- ============================================================================================================
-- 3. AWARDING (internal: not callable by clients)
-- ============================================================================================================
-- Inserts one ledger row; returns true when it was new. Never raises for a duplicate.
CREATE OR REPLACE FUNCTION public.award_points(p_student UUID, p_points INTEGER, p_reason TEXT, p_ref TEXT, p_note TEXT DEFAULT NULL, p_by UUID DEFAULT NULL)
RETURNS BOOLEAN
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_rows INTEGER;
BEGIN
    IF p_student IS NULL OR p_points IS NULL OR p_points = 0 THEN RETURN false; END IF;
    INSERT INTO public.points_ledger (student_id, points, reason, ref_id, note, created_by)
    VALUES (p_student, p_points, p_reason, COALESCE(p_ref, ''), left(p_note, 200), p_by)
    ON CONFLICT (student_id, reason, ref_id) DO NOTHING;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RETURN v_rows > 0;
END;
$$;
REVOKE ALL ON FUNCTION public.award_points(UUID, INTEGER, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.points_balance(p_student UUID)
RETURNS INTEGER
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT COALESCE(sum(points), 0)::int FROM public.points_ledger WHERE student_id = p_student; $$;
REVOKE ALL ON FUNCTION public.points_balance(UUID) FROM PUBLIC, anon, authenticated;

-- Attendance: present = +2. Corrected away from present = the award is withdrawn.
CREATE OR REPLACE FUNCTION public.engagement_on_attendance()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
    BEGIN
        IF TG_OP = 'DELETE' THEN
            DELETE FROM public.points_ledger WHERE student_id = OLD.student_id AND reason = 'attendance' AND ref_id = OLD.id::text;
            RETURN OLD;
        END IF;
        IF NEW.status::text = 'present' THEN
            PERFORM public.award_points(NEW.student_id, 2, 'attendance', NEW.id::text, 'Present on ' || to_char(NEW.date, 'DD Mon'));
        ELSIF TG_OP = 'UPDATE' THEN
            DELETE FROM public.points_ledger WHERE student_id = NEW.student_id AND reason = 'attendance' AND ref_id = NEW.id::text;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_attendance: %', SQLERRM; -- never block the register
    END;
    RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS engagement_attendance_points ON public.attendance;
CREATE TRIGGER engagement_attendance_points AFTER INSERT OR UPDATE OF status OR DELETE ON public.attendance
    FOR EACH ROW EXECUTE FUNCTION public.engagement_on_attendance();

-- Homework submitted on or before the due date (IST) = +5. Undated homework counts as on time.
CREATE OR REPLACE FUNCTION public.engagement_on_homework_submission()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_due TIMESTAMPTZ; v_title TEXT;
BEGIN
    BEGIN
        IF TG_OP = 'DELETE' THEN
            DELETE FROM public.points_ledger WHERE student_id = OLD.student_id AND reason = 'homework' AND ref_id = OLD.homework_id::text;
            RETURN OLD;
        END IF;
        SELECT h.due_date, h.title INTO v_due, v_title FROM public.homework h WHERE h.id = NEW.homework_id;
        IF v_due IS NULL OR (COALESCE(NEW.submitted_at, now()) AT TIME ZONE 'Asia/Kolkata')::date <= (v_due AT TIME ZONE 'Asia/Kolkata')::date THEN
            PERFORM public.award_points(NEW.student_id, 5, 'homework', NEW.homework_id::text, left('On time: ' || COALESCE(v_title, 'homework'), 200));
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_homework_submission: %', SQLERRM;
    END;
    RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS engagement_homework_points ON public.homework_submissions;
CREATE TRIGGER engagement_homework_points AFTER INSERT OR DELETE ON public.homework_submissions
    FOR EACH ROW EXECUTE FUNCTION public.engagement_on_homework_submission();

-- Quiz points by score: >=90% +10, >=75% +7, >=50% +5, otherwise +2 for taking it.
CREATE OR REPLACE FUNCTION public.quiz_points_for(p_percent NUMERIC)
RETURNS INTEGER
LANGUAGE sql IMMUTABLE
AS $$ SELECT CASE WHEN p_percent IS NULL THEN 2 WHEN p_percent >= 90 THEN 10 WHEN p_percent >= 75 THEN 7 WHEN p_percent >= 50 THEN 5 ELSE 2 END; $$;

CREATE OR REPLACE FUNCTION public.engagement_on_quiz_submission()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_max NUMERIC; v_title TEXT; v_pct NUMERIC;
BEGIN
    BEGIN
        IF NEW.submitted_at IS NULL OR NEW.score IS NULL THEN RETURN NEW; END IF;
        SELECT q.max_score, q.title INTO v_max, v_title FROM public.quizzes q WHERE q.id = NEW.quiz_id;
        v_pct := NEW.score::numeric * 100 / NULLIF(COALESCE(NULLIF(NEW.max_score, 0), v_max), 0);
        PERFORM public.award_points(NEW.student_id, public.quiz_points_for(v_pct), 'quiz', NEW.quiz_id::text,
            left('Quiz: ' || COALESCE(v_title, 'quiz') || COALESCE(' (' || round(v_pct)::text || '%)', ''), 200));
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_quiz_submission: %', SQLERRM;
    END;
    RETURN NEW;
END;
$$;
DO $$
BEGIN
    IF to_regclass('public.quiz_submissions') IS NOT NULL THEN
        DROP TRIGGER IF EXISTS engagement_quiz_points ON public.quiz_submissions;
        CREATE TRIGGER engagement_quiz_points AFTER INSERT OR UPDATE OF submitted_at, score ON public.quiz_submissions
            FOR EACH ROW EXECUTE FUNCTION public.engagement_on_quiz_submission();
    END IF;
END $$;

-- Test mark >= 90% = +10 (online-quiz exams excluded: the quiz already paid). Corrected below 90% = withdrawn.
CREATE OR REPLACE FUNCTION public.engagement_on_mark()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_total NUMERIC; v_name TEXT; v_desc TEXT; v_pct NUMERIC; v_quiz BOOLEAN := false;
BEGIN
    BEGIN
        IF TG_OP = 'DELETE' THEN
            DELETE FROM public.points_ledger WHERE student_id = OLD.student_id AND reason = 'marks' AND ref_id = OLD.exam_id::text;
            RETURN OLD;
        END IF;
        SELECT x.total_marks, x.name, x.description INTO v_total, v_name, v_desc FROM public.exams x WHERE x.id = NEW.exam_id;
        IF to_regclass('public.quizzes') IS NOT NULL THEN
            EXECUTE 'SELECT EXISTS (SELECT 1 FROM public.quizzes WHERE exam_id = $1)' INTO v_quiz USING NEW.exam_id;
        END IF;
        IF v_quiz OR COALESCE(v_desc, '') = 'Online quiz (auto-graded)' THEN RETURN NEW; END IF;
        v_pct := NEW.score::numeric * 100 / COALESCE(NULLIF(v_total, 0), 100);
        IF v_pct >= 90 THEN
            PERFORM public.award_points(NEW.student_id, 10, 'marks', NEW.exam_id::text,
                left('Scored ' || round(v_pct)::text || '% in ' || COALESCE(v_name, 'a test'), 200));
        ELSE
            DELETE FROM public.points_ledger WHERE student_id = NEW.student_id AND reason = 'marks' AND ref_id = NEW.exam_id::text;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'engagement_on_mark: %', SQLERRM;
    END;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS engagement_mark_points ON public.marks;
CREATE TRIGGER engagement_mark_points AFTER INSERT OR UPDATE OF score OR DELETE ON public.marks
    FOR EACH ROW EXECUTE FUNCTION public.engagement_on_mark();

REVOKE ALL ON FUNCTION public.engagement_on_attendance(), public.engagement_on_homework_submission(),
    public.engagement_on_quiz_submission(), public.engagement_on_mark() FROM PUBLIC, anon, authenticated;

-- ============================================================================================================
-- 4. WEEKLY CHALLENGES
-- ============================================================================================================
-- Evaluates every active challenge for [p_student] in the current IST week (Mon-Sun), pays completed ones once
-- (ref = challenge:week) and returns the progress. Called by record_daily_activity() and my_challenges().
CREATE OR REPLACE FUNCTION public.evaluate_challenges(p_student UUID)
RETURNS TABLE (id UUID, title TEXT, description TEXT, kind TEXT, target INTEGER, progress INTEGER, bonus_points INTEGER,
               completed BOOLEAN, awarded BOOLEAN, week_start DATE)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_ws DATE := date_trunc('week', (now() AT TIME ZONE 'Asia/Kolkata')::date)::date;
    v_we DATE;
    v_from TIMESTAMPTZ;
    v_to TIMESTAMPTZ;
    c RECORD;
    v_prog INTEGER;
    v_target INTEGER;
    v_done BOOLEAN;
    v_absent INTEGER;
    v_ref TEXT;
BEGIN
    v_we := v_ws + 6;
    v_from := v_ws::timestamp AT TIME ZONE 'Asia/Kolkata';
    v_to := (v_we + 1)::timestamp AT TIME ZONE 'Asia/Kolkata';
    FOR c IN
        SELECT w.* FROM public.weekly_challenges w
         WHERE w.is_active
           AND (w.batch_id IS NULL OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.batch_id = w.batch_id AND e.student_id = p_student AND e.is_active))
         ORDER BY w.created_at
    LOOP
        v_target := c.target;
        v_done := false;
        IF c.kind = 'homework_all' THEN
            SELECT count(*)::int, count(s.id)::int INTO v_target, v_prog
              FROM public.homework h
              LEFT JOIN public.homework_submissions s ON s.homework_id = h.id AND s.student_id = p_student
             WHERE h.due_date IS NOT NULL
               AND (h.due_date AT TIME ZONE 'Asia/Kolkata')::date BETWEEN v_ws AND v_we
               AND (h.student_id = p_student OR (h.student_id IS NULL AND h.batch_id IN (
                    SELECT e.batch_id FROM public.enrollments e WHERE e.student_id = p_student AND e.is_active)));
            v_done := v_target > 0 AND v_prog >= v_target;
        ELSIF c.kind = 'attendance_all' THEN
            SELECT count(*) FILTER (WHERE a.status::text IN ('present', 'late'))::int, count(*) FILTER (WHERE a.status::text = 'absent')::int
              INTO v_prog, v_absent
              FROM public.attendance a WHERE a.student_id = p_student AND a.date BETWEEN v_ws AND v_we;
            v_done := v_absent = 0 AND v_prog >= v_target;
        ELSIF c.kind = 'quiz_count' THEN
            v_prog := 0;
            IF to_regclass('public.quiz_submissions') IS NOT NULL THEN
                EXECUTE 'SELECT count(*)::int FROM public.quiz_submissions WHERE student_id = $1 AND submitted_at >= $2 AND submitted_at < $3'
                   INTO v_prog USING p_student, v_from, v_to;
            END IF;
            v_done := v_prog >= v_target;
        ELSIF c.kind = 'active_days' THEN
            SELECT count(*)::int INTO v_prog FROM public.student_activity_days d
             WHERE d.student_id = p_student AND d.day BETWEEN v_ws AND v_we AND NOT d.frozen;
            v_done := v_prog >= v_target;
        ELSE -- points_earned
            SELECT COALESCE(sum(l.points), 0)::int INTO v_prog FROM public.points_ledger l
             WHERE l.student_id = p_student AND l.created_at >= v_from AND l.created_at < v_to
               AND l.reason IN ('attendance', 'homework', 'quiz', 'marks', 'daily');
            v_done := v_prog >= v_target;
        END IF;

        v_ref := c.id::text || ':' || v_ws::text;
        IF v_done THEN
            PERFORM public.award_points(p_student, c.bonus_points, 'challenge', v_ref, left('Challenge: ' || c.title, 200));
        END IF;

        id := c.id; title := c.title; description := c.description; kind := c.kind;
        target := v_target; progress := LEAST(COALESCE(v_prog, 0), GREATEST(v_target, 0)); bonus_points := c.bonus_points;
        completed := v_done; week_start := v_ws;
        awarded := EXISTS (SELECT 1 FROM public.points_ledger l WHERE l.student_id = p_student AND l.reason = 'challenge' AND l.ref_id = v_ref);
        RETURN NEXT;
    END LOOP;
    RETURN;
END;
$$;
REVOKE ALL ON FUNCTION public.evaluate_challenges(UUID) FROM PUBLIC, anon, authenticated;

-- This week's challenges for a student the caller may view (student, parent, tutor, admin).
CREATE OR REPLACE FUNCTION public.my_challenges(p_student UUID DEFAULT NULL)
RETURNS TABLE (id UUID, title TEXT, description TEXT, kind TEXT, target INTEGER, progress INTEGER, bonus_points INTEGER,
               completed BOOLEAN, awarded BOOLEAN, week_start DATE)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_student UUID := COALESCE(p_student, auth.uid());
BEGIN
    IF NOT public.engagement_can_view(v_student) THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    RETURN QUERY SELECT * FROM public.evaluate_challenges(v_student);
END;
$$;
REVOKE ALL ON FUNCTION public.my_challenges(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_challenges(UUID) TO authenticated;

-- ============================================================================================================
-- 5. DAILY ACTIVITY + STREAK
-- ============================================================================================================
-- Streak as shown today: a streak whose last active day is older than yesterday is broken
-- (unless the unused weekly freeze still bridges exactly one missed day).
CREATE OR REPLACE FUNCTION public.streak_display(p_current INTEGER, p_last DATE, p_tokens INTEGER, p_today DATE)
RETURNS INTEGER
LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE
        WHEN p_last IS NULL THEN 0
        WHEN p_today - p_last <= 1 THEN p_current
        WHEN p_today - p_last = 2 AND COALESCE(p_tokens, 0) > 0 THEN p_current
        ELSE 0 END;
$$;

-- Students: call once per app open (the app throttles to once per IST day). Returns the streak state.
-- Other roles: returns NULL and does nothing.
CREATE OR REPLACE FUNCTION public.record_daily_activity()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_week DATE := date_trunc('week', (now() AT TIME ZONE 'Asia/Kolkata')::date)::date;
    s public.student_streaks%ROWTYPE;
    v_gap INTEGER;
    v_froze BOOLEAN := false;
    v_new_day BOOLEAN := false;
    m INTEGER;
BEGIN
    IF v_uid IS NULL OR COALESCE(public.get_auth_role()::text, '') <> 'student' THEN RETURN NULL; END IF;

    INSERT INTO public.student_streaks (student_id, freeze_week) VALUES (v_uid, v_week) ON CONFLICT (student_id) DO NOTHING;
    SELECT * INTO s FROM public.student_streaks WHERE student_id = v_uid FOR UPDATE;

    -- New week: the free freeze comes back (one per week, never stacked).
    IF s.freeze_week IS NULL OR s.freeze_week < v_week THEN
        s.freeze_tokens := 1;
        s.freeze_week := v_week;
    END IF;

    IF s.last_active_date IS NULL OR s.last_active_date < v_today THEN
        v_new_day := true;
        v_gap := CASE WHEN s.last_active_date IS NULL THEN NULL ELSE v_today - s.last_active_date END;
        IF v_gap = 1 THEN
            s.current_streak := s.current_streak + 1;
        ELSIF v_gap = 2 AND s.freeze_tokens > 0 THEN
            s.freeze_tokens := s.freeze_tokens - 1;
            s.current_streak := s.current_streak + 1;
            v_froze := true;
            INSERT INTO public.student_activity_days (student_id, day, frozen) VALUES (v_uid, v_today - 1, true) ON CONFLICT DO NOTHING;
        ELSE
            s.current_streak := 1;
        END IF;
        s.longest_streak := GREATEST(s.longest_streak, s.current_streak);
        s.last_active_date := v_today;
        INSERT INTO public.student_activity_days (student_id, day) VALUES (v_uid, v_today) ON CONFLICT DO NOTHING;
        PERFORM public.award_points(v_uid, 1, 'daily', v_today::text, 'Daily check-in');

        FOREACH m IN ARRAY ARRAY[7, 30, 100] LOOP
            IF s.current_streak = m THEN
                PERFORM public.award_points(v_uid, CASE m WHEN 7 THEN 20 WHEN 30 THEN 50 ELSE 150 END, 'streak_bonus',
                    m::text || ':' || v_today::text, m::text || '-day streak bonus');
                BEGIN -- also an achievement parents can see (table from 20261002_student_achievements.sql)
                    EXECUTE 'INSERT INTO public.student_achievements (student_id, key, title) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING'
                    USING v_uid, 'streak:' || m::text || ':' || v_today::text, m::text || '-day study streak';
                EXCEPTION WHEN OTHERS THEN NULL;
                END;
            END IF;
        END LOOP;
    END IF;

    UPDATE public.student_streaks
       SET current_streak = s.current_streak, longest_streak = s.longest_streak, last_active_date = s.last_active_date,
           freeze_tokens = s.freeze_tokens, freeze_week = s.freeze_week, updated_at = now()
     WHERE student_id = v_uid;

    IF v_new_day THEN
        BEGIN
            PERFORM 1 FROM public.evaluate_challenges(v_uid);
        EXCEPTION WHEN OTHERS THEN RAISE WARNING 'evaluate_challenges: %', SQLERRM;
        END;
    END IF;

    RETURN jsonb_build_object('current_streak', s.current_streak, 'longest_streak', s.longest_streak,
        'last_active_date', s.last_active_date, 'freeze_tokens', s.freeze_tokens, 'new_day', v_new_day, 'used_freeze', v_froze,
        'balance', public.points_balance(v_uid));
END;
$$;
REVOKE ALL ON FUNCTION public.record_daily_activity() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_daily_activity() TO authenticated;

-- Everything the rewards screen header needs in one call.
CREATE OR REPLACE FUNCTION public.rewards_overview(p_student UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_student UUID := COALESCE(p_student, auth.uid());
    v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
    v_ws DATE := date_trunc('week', (now() AT TIME ZONE 'Asia/Kolkata')::date)::date;
    s public.student_streaks%ROWTYPE;
    v_days JSONB;
BEGIN
    IF NOT public.engagement_can_view(v_student) THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    SELECT * INTO s FROM public.student_streaks WHERE student_id = v_student;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('day', d.day, 'frozen', d.frozen) ORDER BY d.day), '[]'::jsonb) INTO v_days
      FROM public.student_activity_days d WHERE d.student_id = v_student AND d.day > v_today - 42;
    RETURN jsonb_build_object(
        'balance', public.points_balance(v_student),
        'lifetime_earned', (SELECT COALESCE(sum(points), 0) FROM public.points_ledger WHERE student_id = v_student AND points > 0 AND reason <> 'refund'),
        'week_earned', (SELECT COALESCE(sum(points), 0) FROM public.points_ledger WHERE student_id = v_student AND points > 0 AND reason <> 'refund'
                          AND created_at >= (v_ws::timestamp AT TIME ZONE 'Asia/Kolkata')),
        'current_streak', public.streak_display(COALESCE(s.current_streak, 0), s.last_active_date,
                              CASE WHEN s.freeze_week IS NULL OR s.freeze_week < v_ws THEN 1 ELSE s.freeze_tokens END, v_today),
        'longest_streak', COALESCE(s.longest_streak, 0),
        'last_active_date', s.last_active_date,
        'freeze_tokens', CASE WHEN s.freeze_week IS NULL OR s.freeze_week < v_ws THEN 1 ELSE COALESCE(s.freeze_tokens, 1) END,
        'today', v_today,
        'days', v_days,
        'pending_redemptions', (SELECT count(*) FROM public.reward_redemptions WHERE student_id = v_student AND status IN ('requested', 'approved'))
    );
END;
$$;
REVOKE ALL ON FUNCTION public.rewards_overview(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rewards_overview(UUID) TO authenticated;

-- ============================================================================================================
-- 6. REWARDS STORE
-- ============================================================================================================
-- Student redeems an item: balance check, stock decrement, ledger debit and the request, all in one transaction.
CREATE OR REPLACE FUNCTION public.redeem_reward(p_item UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    i public.reward_items%ROWTYPE;
    v_balance INTEGER;
    v_id UUID;
BEGIN
    IF v_uid IS NULL OR COALESCE(public.get_auth_role()::text, '') <> 'student' THEN
        RAISE EXCEPTION 'Only students can redeem rewards' USING ERRCODE = '42501';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('points:' || v_uid::text, 0));

    SELECT * INTO i FROM public.reward_items WHERE id = p_item FOR UPDATE;
    IF NOT FOUND OR NOT i.is_active THEN RAISE EXCEPTION 'This reward is not available any more'; END IF;
    IF i.stock IS NOT NULL AND i.stock <= 0 THEN RAISE EXCEPTION 'This reward is out of stock'; END IF;
    IF (SELECT count(*) FROM public.reward_redemptions WHERE student_id = v_uid AND status = 'requested') >= 3 THEN
        RAISE EXCEPTION 'You already have 3 requests waiting. Wait for the admin to approve them first.';
    END IF;

    v_balance := public.points_balance(v_uid);
    IF v_balance < i.cost_points THEN
        RAISE EXCEPTION 'Not enough points: you have %, this reward needs %', v_balance, i.cost_points;
    END IF;

    IF i.stock IS NOT NULL THEN UPDATE public.reward_items SET stock = stock - 1, updated_at = now() WHERE id = i.id; END IF;
    INSERT INTO public.reward_redemptions (student_id, item_id, item_name, cost_points)
    VALUES (v_uid, i.id, i.name, i.cost_points) RETURNING id INTO v_id;
    PERFORM public.award_points(v_uid, -i.cost_points, 'redeem', v_id::text, left('Redeemed: ' || i.name, 200), v_uid);

    RETURN jsonb_build_object('id', v_id, 'balance', v_balance - i.cost_points);
END;
$$;
REVOKE ALL ON FUNCTION public.redeem_reward(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.redeem_reward(UUID) TO authenticated;

-- Admin: approve / fulfil / reject (refund). The student may cancel their own request while it is still 'requested'.
CREATE OR REPLACE FUNCTION public.decide_redemption(p_id UUID, p_action TEXT, p_note TEXT DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_admin BOOLEAN := public.engagement_is_admin();
    r public.reward_redemptions%ROWTYPE;
    v_status TEXT;
BEGIN
    SELECT * INTO r FROM public.reward_redemptions WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Request not found'; END IF;

    IF p_action = 'cancel' THEN
        IF r.student_id <> v_uid AND NOT v_admin THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
        IF r.status <> 'requested' THEN RAISE EXCEPTION 'Only a request that is still waiting can be cancelled'; END IF;
        v_status := 'cancelled';
    ELSE
        IF NOT v_admin THEN RAISE EXCEPTION 'Only admins can decide reward requests' USING ERRCODE = '42501'; END IF;
        IF p_action = 'approve' AND r.status = 'requested' THEN v_status := 'approved';
        ELSIF p_action = 'fulfil' AND r.status IN ('requested', 'approved') THEN v_status := 'fulfilled';
        ELSIF p_action = 'reject' AND r.status IN ('requested', 'approved') THEN v_status := 'rejected';
        ELSE RAISE EXCEPTION 'Cannot % a request that is %', p_action, r.status;
        END IF;
    END IF;

    UPDATE public.reward_redemptions
       SET status = v_status, note = COALESCE(left(NULLIF(trim(p_note), ''), 200), note),
           decided_by = v_uid, decided_at = now(), fulfilled_at = CASE WHEN v_status = 'fulfilled' THEN now() ELSE fulfilled_at END
     WHERE id = r.id;

    IF v_status IN ('rejected', 'cancelled') THEN
        PERFORM public.award_points(r.student_id, r.cost_points, 'refund', r.id::text,
            left(CASE v_status WHEN 'rejected' THEN 'Refund (request declined): ' ELSE 'Refund (cancelled): ' END || r.item_name, 200), v_uid);
        UPDATE public.reward_items SET stock = stock + 1, updated_at = now() WHERE id = r.item_id AND stock IS NOT NULL;
    END IF;

    BEGIN
        INSERT INTO public.notifications (user_id, sender_id, title, message, type, priority, related_id, link)
        SELECT r.student_id, v_uid,
               CASE v_status WHEN 'approved' THEN 'Reward approved' WHEN 'fulfilled' THEN 'Reward ready'
                             WHEN 'rejected' THEN 'Reward request declined' ELSE 'Reward request cancelled' END,
               left(r.item_name || CASE v_status
                   WHEN 'approved' THEN ' was approved. Collect it at the centre.'
                   WHEN 'fulfilled' THEN ' has been handed over. Enjoy!'
                   WHEN 'rejected' THEN ' was declined; ' || r.cost_points || ' points were returned.' || COALESCE(' ' || NULLIF(trim(p_note), ''), '')
                   ELSE ' was cancelled; your points were returned.' END, 300),
               'announcement', 'normal', r.id, '/student/rewards'
        WHERE v_status <> 'cancelled' OR r.student_id <> v_uid;
    EXCEPTION WHEN OTHERS THEN NULL; -- a notification problem never undoes the decision
    END;
    RETURN v_status;
END;
$$;
REVOKE ALL ON FUNCTION public.decide_redemption(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.decide_redemption(UUID, TEXT, TEXT) TO authenticated;

-- Admin: manual adjustment with a reason (the ledger row records who and why). Balance never goes below 0.
CREATE OR REPLACE FUNCTION public.admin_adjust_points(p_student UUID, p_points INTEGER, p_note TEXT)
RETURNS INTEGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_balance INTEGER;
BEGIN
    IF NOT public.engagement_is_admin() THEN RAISE EXCEPTION 'Only admins can adjust points' USING ERRCODE = '42501'; END IF;
    IF p_points IS NULL OR p_points = 0 OR abs(p_points) > 10000 THEN RAISE EXCEPTION 'Points must be between -10000 and 10000 and not 0'; END IF;
    IF length(trim(COALESCE(p_note, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason for the adjustment'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_student AND role::text = 'student') THEN RAISE EXCEPTION 'Student not found'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('points:' || p_student::text, 0));
    v_balance := public.points_balance(p_student);
    IF v_balance + p_points < 0 THEN RAISE EXCEPTION 'The balance is only % points', v_balance; END IF;
    PERFORM public.award_points(p_student, p_points, 'manual', gen_random_uuid()::text, trim(p_note), auth.uid());
    RETURN v_balance + p_points;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_adjust_points(UUID, INTEGER, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_adjust_points(UUID, INTEGER, TEXT) TO authenticated;

-- Points leaderboard (earned points, spending ignored). Admin: any batch / all; tutor: their batch.
CREATE OR REPLACE FUNCTION public.points_leaderboard(p_batch UUID DEFAULT NULL, p_days INTEGER DEFAULT NULL, p_limit INTEGER DEFAULT 50)
RETURNS TABLE (rank INTEGER, student_id UUID, full_name TEXT, points INTEGER, balance INTEGER, current_streak INTEGER)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE v_from TIMESTAMPTZ := CASE WHEN p_days IS NULL THEN NULL ELSE now() - make_interval(days => p_days) END;
        v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
    IF NOT (public.engagement_is_admin() OR (p_batch IS NOT NULL AND public.is_tutor_of_batch(p_batch))) THEN
        RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH members AS (
        SELECT p.id, p.full_name, p.email FROM public.profiles p
         WHERE p.role::text = 'student' AND p.is_active
           AND (p_batch IS NULL OR EXISTS (SELECT 1 FROM public.enrollments e WHERE e.student_id = p.id AND e.batch_id = p_batch AND e.is_active))
    ),
    earned AS (
        SELECT l.student_id AS sid,
               COALESCE(sum(l.points) FILTER (WHERE l.points > 0 AND l.reason NOT IN ('refund') AND (v_from IS NULL OR l.created_at >= v_from)), 0)::int AS pts,
               COALESCE(sum(l.points), 0)::int AS bal
          FROM public.points_ledger l JOIN members m ON m.id = l.student_id
         GROUP BY l.student_id
    )
    SELECT dense_rank() OVER (ORDER BY e.pts DESC)::int, m.id, COALESCE(NULLIF(trim(m.full_name), ''), split_part(m.email, '@', 1)),
           e.pts, e.bal,
           public.streak_display(COALESCE(s.current_streak, 0), s.last_active_date, s.freeze_tokens, v_today)
      FROM earned e JOIN members m ON m.id = e.sid
      LEFT JOIN public.student_streaks s ON s.student_id = m.id
     WHERE e.pts > 0
     ORDER BY 1, 3
     LIMIT LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
END;
$$;
REVOKE ALL ON FUNCTION public.points_leaderboard(UUID, INTEGER, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.points_leaderboard(UUID, INTEGER, INTEGER) TO authenticated;

-- Parent: a short in-app note of encouragement to their child (3 a day).
CREATE OR REPLACE FUNCTION public.send_encouragement(p_student UUID, p_message TEXT)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_uid UUID := auth.uid(); v_name TEXT; v_msg TEXT := left(trim(COALESCE(p_message, '')), 200);
BEGIN
    IF NOT public.is_parent_of(p_student) THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    IF length(v_msg) < 2 THEN RAISE EXCEPTION 'Write a short message'; END IF;
    IF (SELECT count(*) FROM public.notifications WHERE user_id = p_student AND sender_id = v_uid AND title LIKE 'Cheer from%'
          AND created_at > now() - interval '1 day') >= 3 THEN
        RAISE EXCEPTION 'You can send 3 cheers a day. Try again tomorrow.';
    END IF;
    SELECT COALESCE(NULLIF(trim(full_name), ''), 'your parent') INTO v_name FROM public.profiles WHERE id = v_uid;
    INSERT INTO public.notifications (user_id, sender_id, sender_name, title, message, type, priority, link)
    VALUES (p_student, v_uid, v_name, left('Cheer from ' || v_name, 120), v_msg, 'announcement', 'normal', '/student/rewards');
END;
$$;
REVOKE ALL ON FUNCTION public.send_encouragement(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.send_encouragement(UUID, TEXT) TO authenticated;

-- ============================================================================================================
-- 7. REFERRALS
-- ============================================================================================================
-- The caller's code (created on first use). Students and parents only.
CREATE OR REPLACE FUNCTION public.my_referral_code()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
DECLARE v_uid UUID := auth.uid(); v_code TEXT; v_try INTEGER := 0;
        v_alpha CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
BEGIN
    IF v_uid IS NULL OR COALESCE(public.get_auth_role()::text, '') NOT IN ('student', 'parent') THEN
        RAISE EXCEPTION 'Referral codes are for students and parents' USING ERRCODE = '42501';
    END IF;
    SELECT code INTO v_code FROM public.referral_codes WHERE owner_id = v_uid;
    WHILE v_code IS NULL AND v_try < 20 LOOP
        v_try := v_try + 1;
        v_code := (SELECT string_agg(substr(v_alpha, 1 + floor(random() * length(v_alpha))::int, 1), '') FROM generate_series(1, 6));
        BEGIN
            INSERT INTO public.referral_codes (code, owner_id) VALUES (v_code, v_uid);
        EXCEPTION WHEN unique_violation THEN
            SELECT code INTO v_code FROM public.referral_codes WHERE owner_id = v_uid; -- a parallel call won, or a collision
        END;
    END LOOP;
    RETURN jsonb_build_object('code', v_code,
        'uses', (SELECT count(*) FROM public.referral_uses WHERE referrer_id = v_uid),
        'points', (SELECT COALESCE(sum(points), 0) FROM public.referral_uses WHERE referrer_id = v_uid));
END;
$$;
REVOKE ALL ON FUNCTION public.my_referral_code() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_referral_code() TO authenticated;

-- Public enquiry form: is this code real? (No owner details are revealed.)
CREATE OR REPLACE FUNCTION public.check_referral_code(p_code TEXT)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$ SELECT EXISTS (SELECT 1 FROM public.referral_codes WHERE code = upper(trim(COALESCE(p_code, '')))); $$;
REVOKE ALL ON FUNCTION public.check_referral_code(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.check_referral_code(TEXT) TO anon, authenticated;

-- Admissions: a new student joined with [code]. Called as rpc('apply_referral', {code, new_student_id}). Admin JWT or the service role (backend) only.
-- Pays +100 to the referrer (a parent's points go to their primary / first linked child) and +25 to the new student.
-- Idempotent per new student. Returns {ok, referrer_name, rewarded_student_id, points} or raises with a readable message.
DROP FUNCTION IF EXISTS public.apply_referral(TEXT, UUID); -- parameter names changed during v4 development
CREATE OR REPLACE FUNCTION public.apply_referral(code TEXT, new_student_id UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_code TEXT := upper(trim(COALESCE(apply_referral.code, '')));
    p_new_student UUID := apply_referral.new_student_id;
    rc public.referral_codes%ROWTYPE;
    v_role TEXT;
    v_rewarded UUID;
    v_name TEXT;
    v_existing public.referral_uses%ROWTYPE;
BEGIN
    -- auth.uid() IS NULL: the service role (backend) or the SQL editor; anon has no EXECUTE on this function.
    IF NOT (public.engagement_is_admin() OR COALESCE(auth.jwt() ->> 'role', '') = 'service_role' OR auth.uid() IS NULL) THEN
        RAISE EXCEPTION 'Only the admin can apply referral codes' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO rc FROM public.referral_codes WHERE code = v_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Referral code % does not exist', v_code; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_new_student AND role::text = 'student') THEN
        RAISE EXCEPTION 'The new student was not found';
    END IF;
    SELECT * INTO v_existing FROM public.referral_uses WHERE new_student_id = p_new_student;
    IF FOUND THEN
        IF v_existing.code = v_code THEN
            RETURN jsonb_build_object('ok', true, 'already', true, 'rewarded_student_id', v_existing.rewarded_student_id, 'points', v_existing.points);
        END IF;
        RAISE EXCEPTION 'This student already joined with another referral code';
    END IF;
    IF rc.owner_id = p_new_student OR EXISTS (SELECT 1 FROM public.parent_student WHERE parent_id = rc.owner_id AND student_id = p_new_student) THEN
        RAISE EXCEPTION 'A family cannot refer itself';
    END IF;

    SELECT role::text, COALESCE(NULLIF(trim(full_name), ''), 'Referrer') INTO v_role, v_name FROM public.profiles WHERE id = rc.owner_id;
    IF v_role = 'student' THEN
        v_rewarded := rc.owner_id;
    ELSE
        SELECT ps.student_id INTO v_rewarded FROM public.parent_student ps
         WHERE ps.parent_id = rc.owner_id AND ps.student_id <> p_new_student
         ORDER BY ps.is_primary DESC NULLS LAST, ps.created_at LIMIT 1;
    END IF;

    INSERT INTO public.referral_uses (code, referrer_id, new_student_id, rewarded_student_id, points, created_by)
    VALUES (v_code, rc.owner_id, p_new_student, v_rewarded, CASE WHEN v_rewarded IS NULL THEN 0 ELSE 100 END, auth.uid());
    UPDATE public.referral_codes SET uses = uses + 1 WHERE code = v_code;
    IF v_rewarded IS NOT NULL THEN
        PERFORM public.award_points(v_rewarded, 100, 'referral', p_new_student::text, 'Referral bonus: a friend joined', auth.uid());
    END IF;
    PERFORM public.award_points(p_new_student, 25, 'referral', 'welcome', 'Welcome bonus (joined with a referral code)', auth.uid());
    RETURN jsonb_build_object('ok', true, 'referrer_name', v_name, 'rewarded_student_id', v_rewarded, 'points', CASE WHEN v_rewarded IS NULL THEN 0 ELSE 100 END);
END;
$$;
REVOKE ALL ON FUNCTION public.apply_referral(TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_referral(TEXT, UUID) TO authenticated, service_role;

-- ============================================================================================================
-- 8. MARKETING: happy families (review asks) and the public toppers page
-- ============================================================================================================
-- Admin: active students with attendance >= p_min_pct over the last p_days (at least 4 classes) and a paid fee in the
-- last 45 days, with the best family phone and when they were last asked for a review.
CREATE OR REPLACE FUNCTION public.happy_families(p_min_pct NUMERIC DEFAULT 90, p_days INTEGER DEFAULT 60)
RETURNS TABLE (student_id UUID, full_name TEXT, attendance_pct NUMERIC, classes INTEGER, last_paid_at TIMESTAMPTZ,
               phone TEXT, last_asked_at TIMESTAMPTZ)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
    IF NOT public.engagement_is_admin() THEN RAISE EXCEPTION 'Not allowed' USING ERRCODE = '42501'; END IF;
    RETURN QUERY
    WITH att AS (
        SELECT a.student_id AS sid, count(*)::int AS n,
               round(100.0 * count(*) FILTER (WHERE a.status::text IN ('present', 'late')) / count(*), 1) AS pct
          FROM public.attendance a
         WHERE a.date >= (now() AT TIME ZONE 'Asia/Kolkata')::date - GREATEST(COALESCE(p_days, 60), 7)
         GROUP BY a.student_id
    ),
    paid AS (
        SELECT pm.student_id AS sid, max(COALESCE(pm.paid_at, pm.updated_at)) AS at
          FROM public.payments pm
         WHERE pm.status::text = 'paid' AND COALESCE(pm.paid_at, pm.updated_at) > now() - interval '45 days'
         GROUP BY pm.student_id
    )
    SELECT p.id, COALESCE(NULLIF(trim(p.full_name), ''), split_part(p.email, '@', 1)), att.pct, att.n, paid.at,
           COALESCE(NULLIF(trim(p.father_phone), ''), NULLIF(trim(p.mother_phone), ''), NULLIF(trim(p.phone), '')),
           (SELECT max(r.created_at) FROM public.review_requests r WHERE r.student_id = p.id)
      FROM public.profiles p
      JOIN att ON att.sid = p.id
      JOIN paid ON paid.sid = p.id
     WHERE p.role::text = 'student' AND p.is_active AND att.n >= 4 AND att.pct >= COALESCE(p_min_pct, 90)
     ORDER BY att.pct DESC, att.n DESC
     LIMIT 300;
END;
$$;
REVOKE ALL ON FUNCTION public.happy_families(NUMERIC, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.happy_families(NUMERIC, INTEGER) TO authenticated;

-- Public (no sign-in): consented students ranked by their average test percentage over the last p_days.
-- Only first name + last initial, one batch name and scores; the photo only with photo consent.
CREATE OR REPLACE FUNCTION public.public_toppers(p_days INTEGER DEFAULT 120)
RETURNS TABLE (rank INTEGER, display_name TEXT, batch_name TEXT, avg_percent NUMERIC, best_percent NUMERIC, tests INTEGER, photo_url TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
#variable_conflict use_column
DECLARE v_from DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date - LEAST(GREATEST(COALESCE(p_days, 120), 7), 400);
BEGIN
    RETURN QUERY
    WITH scores AS (
        SELECT m.student_id AS sid, m.score::numeric * 100 / COALESCE(NULLIF(x.total_marks, 0), 100) AS pct
          FROM public.marks m
          JOIN public.exams x ON x.id = m.exam_id
          JOIN public.marketing_consents mc ON mc.student_id = m.student_id AND mc.show_on_toppers
         WHERE x.exam_date >= v_from AND m.score IS NOT NULL
           AND COALESCE(x.description, '') <> 'Online quiz (auto-graded)'
    ),
    agg AS (
        SELECT sid, avg(LEAST(pct, 100)) AS avg_pct, max(LEAST(pct, 100)) AS best, count(*)::int AS n FROM scores GROUP BY sid
    )
    SELECT dense_rank() OVER (ORDER BY round(a.avg_pct, 1) DESC)::int,
           CASE
               WHEN NULLIF(trim(p.full_name), '') IS NULL THEN 'Student'
               WHEN array_length(regexp_split_to_array(trim(p.full_name), '\s+'), 1) = 1 THEN trim(p.full_name)
               ELSE split_part(trim(p.full_name), ' ', 1) || ' '
                    || upper(left((regexp_split_to_array(trim(p.full_name), '\s+'))[array_length(regexp_split_to_array(trim(p.full_name), '\s+'), 1)], 1)) || '.'
           END,
           (SELECT b.name FROM public.enrollments e JOIN public.batches b ON b.id = e.batch_id
             WHERE e.student_id = p.id AND e.is_active AND b.is_active ORDER BY b.name LIMIT 1),
           round(a.avg_pct, 1), round(a.best, 1), a.n,
           CASE WHEN mc.show_photo AND p.avatar_url ~* '^https://' THEN p.avatar_url END
      FROM agg a
      JOIN public.profiles p ON p.id = a.sid AND p.is_active AND p.role::text = 'student'
      JOIN public.marketing_consents mc ON mc.student_id = p.id
     ORDER BY 1, 2
     LIMIT 60;
END;
$$;
REVOKE ALL ON FUNCTION public.public_toppers(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.public_toppers(INTEGER) TO anon, authenticated;

-- Public certificate check (the QR on every certificate opens /verify/<number>).
CREATE OR REPLACE FUNCTION public.verify_certificate(p_number TEXT)
RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
    SELECT jsonb_build_object('number', c.number, 'student_name', c.student_name, 'type', c.type, 'title', c.title,
                              'description', c.description, 'issued_on', c.issued_on, 'revoked', c.revoked)
      FROM public.certificates c WHERE c.number = upper(trim(COALESCE(p_number, ''))) LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.verify_certificate(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.verify_certificate(TEXT) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
