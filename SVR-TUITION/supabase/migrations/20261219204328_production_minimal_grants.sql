set local lock_timeout = '2s';
set local statement_timeout = '25s';
set local search_path = public, pg_catalog;
-- No application role needs table administration. Keep DML and service grants intact.
revoke truncate, references, trigger, maintain on all tables in schema public from anon, authenticated;
alter default privileges for role postgres in schema public revoke truncate, references, trigger, maintain on tables from anon, authenticated;
