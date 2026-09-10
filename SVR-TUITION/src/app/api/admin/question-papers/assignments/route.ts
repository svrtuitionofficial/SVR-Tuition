import { NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'

export async function GET() {
  try {
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }
    const { data: { session } } = await supabase.auth.getSession()

    if (!session) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', session.user.id)
      .single()

    if (profile?.role !== 'admin') {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    const { data: assignments, error } = await supabase
      .from('question_paper_assignments')
      .select(`
        *,
        folder:question_paper_folders(*),
        batch:batches(name),
        student:profiles(full_name)
      `)
      .order('assigned_at', { ascending: false })

    if (error) throw error

    return NextResponse.json({ assignments })
  } catch (error: any) {
    console.error('[API] Error fetching assignments:', error)
    return NextResponse.json({ error: error.message || 'Internal Server Error' }, { status: 500 })
  }
}
