-- Add marksheet_photos column to marks table
ALTER TABLE public.marks ADD COLUMN IF NOT EXISTS marksheet_photos jsonb DEFAULT '[]'::jsonb;

-- Migrate existing data from marksheet_url to marksheet_photos array
UPDATE public.marks 
SET marksheet_photos = jsonb_build_array(
  jsonb_build_object(
    'url', marksheet_url,
    'name', 'Marksheet'
  )
)
WHERE marksheet_url IS NOT NULL AND (marksheet_photos IS NULL OR marksheet_photos = '[]'::jsonb);
