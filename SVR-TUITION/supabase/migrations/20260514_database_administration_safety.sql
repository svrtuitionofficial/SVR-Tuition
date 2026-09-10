-- Feature 4: Database Administration & Safety
-- This migration sets up automated database pruning via pg_cron
-- and creates audit tables for offline queue tracking

-- ============================================
-- Enable pg_cron Extension
-- ============================================
CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA extensions;

-- Grant usage to authenticated role
GRANT USAGE ON SCHEMA extensions TO postgres;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA extensions TO postgres;

-- ============================================
-- Create Audit Tables for Offline Queue
-- ============================================

-- Table: offline_queue_sync_logs
-- Purpose: Audit trail of all offline queue sync attempts and outcomes
CREATE TABLE IF NOT EXISTS public.offline_queue_sync_logs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    sync_tag TEXT NOT NULL, -- e.g., 'sync-offline-queue', 'sync-attendance-batch123'
    request_url TEXT NOT NULL,
    request_method TEXT NOT NULL DEFAULT 'POST',
    request_body TEXT, -- Serialized JSON
    retry_count INTEGER DEFAULT 0,
    error_message TEXT,
    response_status INTEGER,
    synced BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    synced_at TIMESTAMPTZ,
    dead_lettered BOOLEAN DEFAULT FALSE, -- Marked when retry count exceeds max
    notes TEXT -- Additional context (e.g., reason for dead-letter)
);

-- Indexes for performance and pruning
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_created_at 
    ON public.offline_queue_sync_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_user 
    ON public.offline_queue_sync_logs(user_id);
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_synced 
    ON public.offline_queue_sync_logs(synced);
CREATE INDEX IF NOT EXISTS idx_offline_queue_sync_dead_lettered 
    ON public.offline_queue_sync_logs(dead_lettered);

-- Enable RLS
ALTER TABLE public.offline_queue_sync_logs ENABLE ROW LEVEL SECURITY;

-- Policies for audit table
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

-- Table: database_maintenance_log
-- Purpose: Log of all maintenance tasks and pruning operations
CREATE TABLE IF NOT EXISTS public.database_maintenance_log (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    task_name TEXT NOT NULL, -- e.g., 'prune_old_notifications', 'prune_offline_queue_logs'
    records_affected INTEGER DEFAULT 0,
    execution_time_ms INTEGER, -- How long the task took
    status TEXT NOT NULL DEFAULT 'pending', -- 'pending', 'completed', 'failed'
    error_message TEXT,
    started_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    completed_at TIMESTAMPTZ,
    notes TEXT
);

-- Indexes for maintenance log
CREATE INDEX IF NOT EXISTS idx_maintenance_log_task 
    ON public.database_maintenance_log(task_name);
CREATE INDEX IF NOT EXISTS idx_maintenance_log_started 
    ON public.database_maintenance_log(started_at DESC);
CREATE INDEX IF NOT EXISTS idx_maintenance_log_status 
    ON public.database_maintenance_log(status);

-- Enable RLS
ALTER TABLE public.database_maintenance_log ENABLE ROW LEVEL SECURITY;

-- Policies for maintenance log (admin only)
DROP POLICY IF EXISTS "Admins can view maintenance logs" ON public.database_maintenance_log;
CREATE POLICY "Admins can view maintenance logs" ON public.database_maintenance_log
    FOR SELECT USING (
        EXISTS (SELECT 1 FROM profiles WHERE id = (select auth.uid()) AND role = 'admin')
    );

DROP POLICY IF EXISTS "System can insert maintenance logs" ON public.database_maintenance_log;
CREATE POLICY "System can insert maintenance logs" ON public.database_maintenance_log
    FOR INSERT WITH CHECK (true);

-- ============================================
-- Pruning Functions (for pg_cron jobs)
-- ============================================

-- Function: Prune old notifications (> 90 days)
CREATE OR REPLACE FUNCTION public.prune_old_notifications()
RETURNS TABLE(records_deleted integer, task_name text, status text) AS $$
DECLARE
    v_records_deleted INTEGER;
    v_maintenance_id UUID;
BEGIN
    -- Log the task
    INSERT INTO public.database_maintenance_log (task_name, status)
    VALUES ('prune_old_notifications', 'pending')
    RETURNING id INTO v_maintenance_id;

    -- Delete old notifications (older than 90 days)
    DELETE FROM public.notifications
    WHERE created_at < NOW() - INTERVAL '90 days';
    
    GET DIAGNOSTICS v_records_deleted = ROW_COUNT;

    -- Update maintenance log
    UPDATE public.database_maintenance_log
    SET status = 'completed',
        records_affected = v_records_deleted,
        completed_at = NOW(),
        execution_time_ms = EXTRACT(EPOCH FROM (NOW() - started_at))::INTEGER * 1000
    WHERE id = v_maintenance_id;

    RETURN QUERY SELECT v_records_deleted, 'prune_old_notifications'::text, 'completed'::text;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Function: Prune old offline queue sync logs (> 30 days)
CREATE OR REPLACE FUNCTION public.prune_old_offline_queue_logs()
RETURNS TABLE(records_deleted integer, task_name text, status text) AS $$
DECLARE
    v_records_deleted INTEGER;
    v_maintenance_id UUID;
BEGIN
    -- Log the task
    INSERT INTO public.database_maintenance_log (task_name, status)
    VALUES ('prune_old_offline_queue_logs', 'pending')
    RETURNING id INTO v_maintenance_id;

    -- Delete old sync logs (older than 30 days) that were successfully synced
    DELETE FROM public.offline_queue_sync_logs
    WHERE created_at < NOW() - INTERVAL '30 days'
    AND synced = true;
    
    GET DIAGNOSTICS v_records_deleted = ROW_COUNT;

    -- Update maintenance log
    UPDATE public.database_maintenance_log
    SET status = 'completed',
        records_affected = v_records_deleted,
        completed_at = NOW(),
        execution_time_ms = EXTRACT(EPOCH FROM (NOW() - started_at))::INTEGER * 1000
    WHERE id = v_maintenance_id;

    RETURN QUERY SELECT v_records_deleted, 'prune_old_offline_queue_logs'::text, 'completed'::text;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Function: Archive dead-lettered offline queue logs (> 90 days)
-- Dead-lettered entries are kept longer for debugging before archival
CREATE OR REPLACE FUNCTION public.archive_dead_lettered_queue_logs()
RETURNS TABLE(records_archived integer, task_name text, status text) AS $$
DECLARE
    v_records_archived INTEGER;
    v_maintenance_id UUID;
BEGIN
    -- Log the task
    INSERT INTO public.database_maintenance_log (task_name, status)
    VALUES ('archive_dead_lettered_queue_logs', 'pending')
    RETURNING id INTO v_maintenance_id;

    -- Archive dead-lettered entries older than 90 days by marking them
    -- In production, you might export these to a cold storage system first
    UPDATE public.offline_queue_sync_logs
    SET notes = COALESCE(notes, '') || ' | Archived at ' || NOW()::TEXT
    WHERE created_at < NOW() - INTERVAL '90 days'
    AND dead_lettered = true
    AND notes NOT LIKE '%Archived at%';
    
    GET DIAGNOSTICS v_records_archived = ROW_COUNT;

    -- Update maintenance log
    UPDATE public.database_maintenance_log
    SET status = 'completed',
        records_affected = v_records_archived,
        completed_at = NOW(),
        execution_time_ms = EXTRACT(EPOCH FROM (NOW() - started_at))::INTEGER * 1000
    WHERE id = v_maintenance_id;

    RETURN QUERY SELECT v_records_archived, 'archive_dead_lettered_queue_logs'::text, 'completed'::text;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ============================================
-- Setup pg_cron Scheduled Jobs
-- ============================================

-- Cron Job 1: Prune old notifications daily at 2 AM UTC
-- Pattern: "0 2 * * *" (daily at 2 AM)
-- This should be run via Supabase SQL Editor or via Vercel cron endpoint
SELECT cron.schedule(
    'prune_old_notifications_daily',
    '0 2 * * *',
    'SELECT public.prune_old_notifications()'
);

-- Cron Job 2: Prune old offline queue sync logs weekly on Monday at 3 AM UTC
-- Pattern: "0 3 * * 1" (Monday at 3 AM)
SELECT cron.schedule(
    'prune_old_offline_queue_logs_weekly',
    '0 3 * * 1',
    'SELECT public.prune_old_offline_queue_logs()'
);

-- Cron Job 3: Archive dead-lettered queue logs monthly on the 1st at 4 AM UTC
-- Pattern: "0 4 1 * *" (First day of month at 4 AM)
SELECT cron.schedule(
    'archive_dead_lettered_queue_logs_monthly',
    '0 4 1 * *',
    'SELECT public.archive_dead_lettered_queue_logs()'
);

-- ============================================
-- Database Statistics & Optimization
-- ============================================

-- Enable autovacuum for large tables to maintain performance
ALTER TABLE public.notifications SET (autovacuum_vacuum_scale_factor = 0.01);
ALTER TABLE public.offline_queue_sync_logs SET (autovacuum_vacuum_scale_factor = 0.01);
ALTER TABLE public.database_maintenance_log SET (autovacuum_vacuum_scale_factor = 0.01);

-- ============================================
-- Documentation & Notes
-- ============================================
/*
BACKUP & RECOVERY:
- Supabase provides Point-in-Time Recovery (PITR) via the Supabase dashboard
- Automated backups are retained for 7 days (free tier) or 30 days (Pro tier)
- Manual backups can be taken at any time via the dashboard
- Test restore procedure quarterly to ensure backup integrity

PRUNING RETENTION POLICY:
- Notifications: Deleted after 90 days (users can still view in-app history)
- Successful Sync Logs: Deleted after 30 days (for audit trail)
- Dead-Lettered Entries: Archived after 90 days (for debugging)
- Maintenance Logs: Kept indefinitely (consider manual archival yearly)

MONITORING & ALERTS:
- Monitor maintenance_log table for failed tasks
- Set up alerts if pruning tasks fail or take unusually long
- Review offline_queue_sync_logs for patterns of failed syncs
- Check database size monthly: SELECT pg_size_pretty(pg_database_size('postgres'))

MANUAL PRUNING (if needed):
- SELECT public.prune_old_notifications();
- SELECT public.prune_old_offline_queue_logs();
- SELECT public.archive_dead_lettered_queue_logs();

CRON JOB STATUS:
- Query cron.job to view all scheduled jobs:
  SELECT * FROM cron.job;
- Query cron.job_run_details to view recent runs:
  SELECT * FROM cron.job_run_details ORDER BY start_time DESC LIMIT 10;
*/
