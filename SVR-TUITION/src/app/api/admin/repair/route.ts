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
    // Create profiles only for auth users that have none. Existing profiles are never touched: the old
    // upsert overwrote full_name with '' for every user created without metadata.
    const perPage = 1000
    let scanned = 0
    let created = 0
    const failed: { email: string | undefined; error: string }[] = []

    for (let page = 1; ; page++) {
      const { data, error: authError } = await adminClient.auth.admin.listUsers({ page, perPage })
      if (authError) throw authError
      const users = data.users
      scanned += users.length

      if (users.length > 0) {
        const rows = users.map((user) => {
          const metadata = user.user_metadata || {}
          return {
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
          }
        })

        // INSERT ... ON CONFLICT (id) DO NOTHING: returns only the rows actually created.
        const { data: inserted, error: insertError } = await (adminClient as any)
          .from('profiles')
          .upsert(rows, { onConflict: 'id', ignoreDuplicates: true })
          .select('id')

        if (insertError) {
          failed.push(...users.map((u) => ({ email: u.email, error: insertError.message })))
        } else {
          created += (inserted || []).length
        }
      }

      if (users.length < perPage) break
    }

    return NextResponse.json({
      message: `Scanned ${scanned} users, created ${created} missing profiles`,
      scanned,
      created,
      existing: scanned - created - failed.length,
      failed,
    })
  } catch (error: any) {
    return NextResponse.json({ error: error.message }, { status: 500 })
  }
}
