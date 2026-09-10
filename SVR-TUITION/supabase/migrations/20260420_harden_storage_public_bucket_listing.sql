-- Harden storage policies to prevent bucket-wide object listing.
-- Public buckets can still serve files via /storage/v1/object/public URLs
-- without needing a broad SELECT policy on storage.objects.

DROP POLICY IF EXISTS "Public Read Access" ON storage.objects;
