-- ==============================================================================
-- Migration: Add Tuition Timings Table (Morning & Evening Sessions)
-- Description: Enables daily tuition session configuration (Morning / Evening / Holiday)
--              for any day of any month with batch-specific or center-wide scope.
-- ==============================================================================

-- 1. Create table with structured constraints
CREATE TABLE IF NOT EXISTS public.tuition_timings (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    batch_id UUID REFERENCES public.batches(id) ON DELETE CASCADE,
    date DATE NOT NULL,
    morning_start_time TEXT, -- format: "HH:MM" (e.g. "06:00")
    morning_end_time TEXT,   -- format: "HH:MM" (e.g. "08:00")
    morning_active BOOLEAN DEFAULT true NOT NULL,
    morning_notes TEXT,
    evening_start_time TEXT, -- format: "HH:MM" (e.g. "17:30")
    evening_end_time TEXT,   -- format: "HH:MM" (e.g. "20:30")
    evening_active BOOLEAN DEFAULT true NOT NULL,
    evening_notes TEXT,
    is_holiday BOOLEAN DEFAULT false NOT NULL,
    holiday_reason TEXT,
    created_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    updated_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    updated_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    
    -- Format validation checks
    CONSTRAINT check_morning_start_time CHECK (morning_start_time IS NULL OR morning_start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_morning_end_time CHECK (morning_end_time IS NULL OR morning_end_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_evening_start_time CHECK (evening_start_time IS NULL OR evening_start_time ~ '^[0-2][0-9]:[0-5][0-9]$'),
    CONSTRAINT check_evening_end_time CHECK (evening_end_time IS NULL OR evening_end_time ~ '^[0-2][0-9]:[0-5][0-9]$')
);

-- 2. Partial Unique Indexes ensuring exactly one entry per date for batch or center-wide
CREATE UNIQUE INDEX IF NOT EXISTS idx_tuition_timings_batch_date_unique 
    ON public.tuition_timings(batch_id, date) 
    WHERE batch_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_tuition_timings_general_date_unique 
    ON public.tuition_timings(date) 
    WHERE batch_id IS NULL;

-- 3. Query Performance Indexes
CREATE INDEX IF NOT EXISTS idx_tuition_timings_date ON public.tuition_timings(date);
CREATE INDEX IF NOT EXISTS idx_tuition_timings_batch ON public.tuition_timings(batch_id);

-- 4. Enable Row Level Security (RLS)
ALTER TABLE public.tuition_timings ENABLE ROW LEVEL SECURITY;

-- 5. Security Policies
-- Authenticated users (Students, Parents, Tutors, Admins) can view published timings
DROP POLICY IF EXISTS "Authenticated users can view tuition timings" ON public.tuition_timings;
CREATE POLICY "Authenticated users can view tuition timings" ON public.tuition_timings
    FOR SELECT USING (auth.role() = 'authenticated');

-- Admins have full management privileges
DROP POLICY IF EXISTS "Admins can manage all tuition timings" ON public.tuition_timings;
CREATE POLICY "Admins can manage all tuition timings" ON public.tuition_timings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

-- Tutors can configure timings for their batches and general schedules
DROP POLICY IF EXISTS "Tutors can manage tuition timings" ON public.tuition_timings;
CREATE POLICY "Tutors can manage tuition timings" ON public.tuition_timings
    FOR ALL USING (
        EXISTS (SELECT 1 FROM public.profiles WHERE id = (select auth.uid()) AND role IN ('admin', 'tutor'))
    );

-- 6. Trigger for automated updated_at timestamp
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
