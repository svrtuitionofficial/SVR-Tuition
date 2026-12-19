-- Adds optional total_marks to test_papers so auto-created exams use the paper's actual maximum marks
-- instead of always defaulting to 100. Safe and additive: historical rows stay NULL.
ALTER TABLE public.test_papers
  ADD COLUMN IF NOT EXISTS total_marks INTEGER
  CHECK (total_marks IS NULL OR total_marks BETWEEN 1 AND 1000);

COMMENT ON COLUMN public.test_papers.total_marks IS
  'Optional maximum marks for the test paper (1..1000). NULL falls back to 100 when creating an exam.';
