-- One-off (2026-10-05): undo HTML escaping in batch text. Idempotent. Apply via the Supabase SQL Editor.
--
-- /api/admin/batches/with-links ran sanitizeInput() on name / standard (stored in `subject`) / description /
-- schedule.time, which HTML-escapes: "&" was stored as "&amp;", and every edit re-escaped it ("&amp;amp;" ...).
-- The route now stores plain text (React escapes on render). This decodes the rows already written:
-- any run of "amp;" collapses to "&", then &#x27; ' / &#x2F; / / &quot; " / &lt; < / &gt; > / &#x60; ` / &#x3D; =.
-- A second run finds nothing left to decode.

CREATE OR REPLACE FUNCTION pg_temp.svr_unescape(t text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    prev text;
BEGIN
    IF t IS NULL THEN
        RETURN NULL;
    END IF;
    LOOP
        prev := t;
        t := replace(t, '&amp;', '&');
        EXIT WHEN t = prev;
    END LOOP;
    RETURN replace(replace(replace(replace(replace(replace(replace(t,
        '&#x27;', ''''), '&#x2F;', '/'), '&quot;', '"'), '&lt;', '<'), '&gt;', '>'), '&#x60;', '`'), '&#x3D;', '=');
END $$;

UPDATE public.batches
SET name        = pg_temp.svr_unescape(name),
    subject     = pg_temp.svr_unescape(subject),
    description = pg_temp.svr_unescape(description),
    schedule    = CASE
                      WHEN jsonb_typeof(schedule -> 'time') = 'string'
                      THEN jsonb_set(schedule, '{time}', to_jsonb(pg_temp.svr_unescape(schedule ->> 'time')))
                      ELSE schedule
                  END
WHERE name ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);'
   OR subject ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);'
   OR description ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);'
   OR schedule ->> 'time' ~ '&(amp|quot|lt|gt|#x27|#x2F|#x60|#x3D);';
