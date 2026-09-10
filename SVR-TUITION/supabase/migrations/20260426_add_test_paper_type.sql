-- Add test type on test papers to distinguish home tests from tuition tests.
ALTER TABLE public.test_papers
  ADD COLUMN IF NOT EXISTS test_type TEXT;

UPDATE public.test_papers
SET test_type = 'hometest'
WHERE test_type IS NULL;

ALTER TABLE public.test_papers
  ALTER COLUMN test_type SET DEFAULT 'hometest';

ALTER TABLE public.test_papers
  ALTER COLUMN test_type SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'test_papers_test_type_check'
  ) THEN
    ALTER TABLE public.test_papers
      ADD CONSTRAINT test_papers_test_type_check
      CHECK (test_type IN ('hometest', 'tuition'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_test_papers_test_type ON public.test_papers(test_type);
