-- Allow WebP images in chat and Doubt Desk attachments and align size limit with Vercel 4.5 MB body cap.
UPDATE public.file_limits
SET
  max_file_size_mb = 4,
  allowed_extensions = ARRAY['pdf', 'jpg', 'jpeg', 'png', 'webp', 'doc', 'docx', 'webm', 'm4a', 'ogg', 'mp3', 'wav'],
  updated_at = NOW()
WHERE entity_type = 'chat_attachment';
