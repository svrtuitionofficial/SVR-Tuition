-- Allow voice note audio attachments in chat and Doubt Desk (max 5 MB unchanged).
UPDATE public.file_limits
SET
  allowed_extensions = ARRAY['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx', 'webm', 'm4a', 'ogg', 'mp3', 'wav'],
  updated_at = NOW()
WHERE entity_type = 'chat_attachment';
