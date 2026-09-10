import nextEnv from '@next/env'
import { createClient } from '@supabase/supabase-js'

const { loadEnvConfig } = nextEnv
loadEnvConfig(process.cwd())

async function main() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY

  const supabase = createClient(url, serviceRoleKey)

  console.log('Inspecting data in project:', url)

  const { data: batches, error: batchError } = await supabase.from('batches').select('name')
  if (batchError) {
    console.error('Error fetching batches:', batchError.message)
  } else {
    console.log('Batches found:', batches.length)
    batches.forEach(b => console.log(' -', b.name))
  }

  const { data: profiles, error: profileError } = await supabase.from('profiles').select('email')
  if (profileError) {
    console.error('Error fetching profiles:', profileError.message)
  } else {
    console.log('Profiles found:', profiles.length)
  }
}

main()
