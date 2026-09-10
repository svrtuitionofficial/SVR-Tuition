-- Create missing storage buckets for SVR Tuition
-- This script should be run in the Supabase SQL Editor

-- 1. Create buckets
INSERT INTO storage.buckets (id, name, public)
VALUES 
  ('test-papers', 'test-papers', true),
  ('test-submissions', 'test-submissions', true),
  ('homework', 'homework', true),
  ('chat-attachments', 'chat-attachments', true),
  ('avatars', 'avatars', true)
ON CONFLICT (id) DO NOTHING;

-- 2. Set up RLS for Storage (Allow public read, authenticated write)
-- Note: These policies are basic for development. Adjust for production as needed.

-- POLICY: Public Read Access
DROP POLICY IF EXISTS "Public Read Access" ON storage.objects;
CREATE POLICY "Public Read Access" ON storage.objects FOR SELECT USING (true);

-- POLICY: Authenticated Upload Access
DROP POLICY IF EXISTS "Authenticated Upload Access" ON storage.objects;
CREATE POLICY "Authenticated Upload Access" ON storage.objects FOR INSERT WITH CHECK (auth.role() = 'authenticated');

-- POLICY: User Delete Own Objects
DROP POLICY IF EXISTS "User Delete Own Access" ON storage.objects;
CREATE POLICY "User Delete Own Access" ON storage.objects FOR DELETE USING (auth.uid() = owner);
