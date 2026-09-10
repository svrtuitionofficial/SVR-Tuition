-- Add guardian and personal details for student onboarding
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS father_name TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS father_phone TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS mother_name TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS mother_phone TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS address TEXT;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS date_of_birth DATE;
