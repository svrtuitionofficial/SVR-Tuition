import nextEnv from '@next/env'
import { createClient } from '@supabase/supabase-js'

const { loadEnvConfig } = nextEnv
loadEnvConfig(process.cwd())

async function createUser(email, password, fullName, phone, role = 'student') {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY

  if (!url || !serviceRoleKey) {
    console.error('Error: NEXT_PUBLIC_SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY missing in .env.local')
    process.exit(1)
  }

  const supabase = createClient(url, serviceRoleKey, {
    auth: {
      autoRefreshToken: false,
      persistSession: false
    }
  })

  console.log(`Creating ${role}: ${fullName} (${email})...`)

  // 1. Create user in Auth
  const { data: authData, error: authError } = await supabase.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: {
      full_name: fullName
    }
  })

  if (authError) {
    console.error('Auth Error:', authError.message)
    return
  }

  const user = authData.user
  console.log('Auth user created:', user.id)

  // 2. Create profile
  const { error: profileError } = await supabase
    .from('profiles')
    .upsert({
      id: user.id,
      email,
      full_name: fullName,
      phone: phone || null,
      role,
      is_active: true
    }, { onConflict: 'id' })

  if (profileError) {
    console.error('Profile Error:', profileError.message)
    // Cleanup auth user if profile fails
    await supabase.auth.admin.deleteUser(user.id)
    return
  }

  console.log(`${role} profile created successfully!`)
}

// Get arguments from command line
const args = process.argv.slice(2)
if (args.length < 3) {
  console.log('Usage: node scripts/add-user.mjs <email> <password> <full_name> [phone] [role]')
  console.log('Example: node scripts/add-user.mjs student@example.com password123 "John Doe"')
} else {
  const [email, password, fullName, phone, role] = args
  createUser(email, password, fullName, phone, role)
}
