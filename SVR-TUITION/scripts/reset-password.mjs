import nextEnv from '@next/env'
import { createClient } from '@supabase/supabase-js'

const { loadEnvConfig } = nextEnv
loadEnvConfig(process.cwd())

async function resetPassword(email, newPassword) {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY

  if (!url || !serviceRoleKey) {
    console.error('Error: Credentials missing in .env.local')
    process.exit(1)
  }

  const supabase = createClient(url, serviceRoleKey)

  console.log(`Searching for user: ${email}...`)

  // 1. Get user by email
  const { data: { users }, error: listError } = await supabase.auth.admin.listUsers()
  if (listError) {
    console.error('Error listing users:', listError.message)
    return
  }

  const user = users.find(u => u.email === email)
  if (!user) {
    console.error(`User not found with email: ${email}`)
    return
  }

  // 2. Update password
  const { error: updateError } = await supabase.auth.admin.updateUserById(
    user.id,
    { password: newPassword }
  )

  if (updateError) {
    console.error('Error updating password:', updateError.message)
    return
  }

  console.log(`Successfully updated password for ${email}!`)
}

const args = process.argv.slice(2)
if (args.length < 2) {
  console.log('Usage: node scripts/reset-password.mjs <email> <new_password>')
} else {
  resetPassword(args[0], args[1])
}
