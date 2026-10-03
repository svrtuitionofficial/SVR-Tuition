import type { SupabaseClient } from '@supabase/supabase-js'

const STORAGE_OBJECT_RE = /\/storage\/v1\/object\/(?:public|sign|authenticated)\/([^/?]+)\/([^?]+)/

/**
 * Turn a stored file URL into something viewable now (port of the Flutter app's `resolveStoredFileUrl`).
 * Supabase Storage objects (other than public avatars) get a fresh short-lived signed URL minted with the
 * viewer's own session, so Storage RLS decides access and old signed links in the DB never need to stay
 * valid. Anything else (`/api/files/...` token URLs, Drive links) is returned as is: the PWA is same-origin
 * with the API, so cookies authenticate those.
 */
export async function resolveStoredFileUrl(
  supabase: Pick<SupabaseClient, 'storage'>,
  url: string,
  ttlSeconds = 600
): Promise<string> {
  const m = STORAGE_OBJECT_RE.exec(url)
  if (m && m[1] !== 'avatars') {
    try {
      const { data, error } = await supabase.storage.from(m[1]).createSignedUrl(decodeURIComponent(m[2]), ttlSeconds)
      if (error || !data?.signedUrl) throw error ?? new Error('empty')
      return data.signedUrl
    } catch {
      throw new Error('You do not have access to this file')
    }
  }
  return url
}
