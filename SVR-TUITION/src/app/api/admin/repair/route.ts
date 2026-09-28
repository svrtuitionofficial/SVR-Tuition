import { createAdminClient } from '@/lib/supabase/admin'
import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'

async function requireAdmin() {
  const supabase = await createServerClient()
  if (!supabase) return { error: 'Service unavailable' }

  const { data: { user } } = await supabase.auth.getUser()
  if (!user) return { error: 'Unauthorized' }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'admin') return { error: 'Forbidden' }
  return { user }
}

export const maxDuration = 60

export async function POST(request: NextRequest) {
  const adminCheck = await requireAdmin()
  if (adminCheck.error) {
    return NextResponse.json({ error: adminCheck.error }, { status: 401 })
  }

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  try {
    // 1. List all users from Auth
    const { data: { users }, error: authError } = await adminClient.auth.admin.listUsers()
    
    if (authError) throw authError

    const results = []
    
    // 2. Sync each user to their profile
    for (const user of users) {
      const metadata = user.user_metadata || {}
      
      const { error: profileError } = await (adminClient as any)
        .from('profiles')
        .upsert({
          id: user.id,
          email: user.email,
          full_name: metadata.full_name || '',
          phone: metadata.phone || user.phone || null,
          father_name: metadata.father_name || null,
          father_phone: metadata.father_phone || null,
          mother_name: metadata.mother_name || null,
          mother_phone: metadata.mother_phone || null,
          address: metadata.address || null,
          date_of_birth: metadata.date_of_birth || null,
          updated_at: new Date().toISOString(),
        }, { onConflict: 'id' })

      results.push({
        email: user.email,
        success: !profileError,
        error: profileError?.message
      })
    }

    return NextResponse.json({ 
      message: `Processed ${users.length} users`, 
      results 
    })
  } catch (error: any) {
    return NextResponse.json({ error: error.message }, { status: 500 })
  }
}
