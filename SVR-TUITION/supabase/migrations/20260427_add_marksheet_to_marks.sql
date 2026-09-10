-- Add optional marksheet metadata so tutors can attach per-student result sheets.
ALTER TABLE public.marks
  ADD COLUMN IF NOT EXISTS marksheet_url TEXT;

ALTER TABLE public.marks
  ADD COLUMN IF NOT EXISTS marksheet_file_name TEXT;
