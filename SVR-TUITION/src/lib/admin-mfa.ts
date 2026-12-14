import { createClient } from '@/lib/supabase/server'

/** Matches the shared owner policy and a returning admin's verified authenticator. */
export async function adminNeedsMfa() {
  const client = await createClient()
  if (!client) return false
  const { data, error } = await client.auth.mfa.getAuthenticatorAssuranceLevel()
  if (error) throw new Error('Could not verify the administrator session.')
  if (data.currentLevel === 'aal2') return false
  if (data.nextLevel === 'aal2') return true
  const settings = await client.from('owner_settings').select('require_admin_mfa').eq('id', 1).maybeSingle()
  if (settings.error && !['42P01','PGRST205'].includes(settings.error.code ?? '')) {
    throw new Error('Could not read the administrator verification policy.')
  }
  return settings.data?.require_admin_mfa === true
}
