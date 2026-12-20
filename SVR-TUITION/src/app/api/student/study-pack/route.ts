import { NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { getTodayIST } from '@/lib/date-utils'

const noStore = { 'Cache-Control': 'private, no-store' }

export async function GET() {
  const db = await createClient()
  if (!db) return NextResponse.json({ error: 'Study pack unavailable' }, { status: 503, headers: noStore })
  const { data: { user } } = await db.auth.getUser()
  if (!user) return NextResponse.json({ error: 'Sign in to download your study pack' }, { status: 401, headers: noStore })

  const { data: profile } = await db.from('profiles').select('role, is_active').eq('id', user.id).maybeSingle()
  if (profile?.role !== 'student' || profile.is_active !== true) {
    return NextResponse.json({ error: 'Study packs are available to active students' }, { status: 403, headers: noStore })
  }

  const enrollments = await db.from('enrollments').select('batch_id').eq('student_id', user.id).eq('is_active', true)
  if (enrollments.error) return NextResponse.json({ error: 'Study pack unavailable' }, { status: 503, headers: noStore })

  const batches = (enrollments.data ?? []).map(row => row.batch_id)
  const day = getTodayIST()
  const end = new Date(Date.parse(day + 'T00:00:00Z') + 30 * 86_400_000).toISOString().slice(0, 10)
  const timingQuery = db.from('tuition_timings')
    .select('date, morning_start_time, evening_start_time, morning_active, evening_active, is_holiday')
    .gte('date', day).lte('date', end).order('date').limit(90)
  const timingsForStudent = batches.length
    ? timingQuery.or(`batch_id.is.null,batch_id.in.(${batches.join(',')})`)
    : timingQuery.is('batch_id', null)
  const [homework, exams, materials, timings] = await Promise.all([
    db.from('homework').select('title, description, due_date')
      .or(`due_date.is.null,and(due_date.gte.${day},due_date.lte.${end})`).order('due_date').limit(50),
    batches.length
      ? db.from('exams').select('name, category, exam_date, start_time').in('batch_id', batches)
        .gte('exam_date', day).lte('exam_date', end).order('exam_date').limit(50)
      : { data: [], error: null },
    batches.length
      ? db.from('batch_materials').select('title').in('batch_id', batches)
        .order('created_at', { ascending: false }).limit(30)
      : { data: [], error: null },
    timingsForStudent,
  ])
  if (homework.error || exams.error || materials.error || timings.error) {
    return NextResponse.json({ error: 'Study pack unavailable' }, { status: 503, headers: noStore })
  }

  const lines = [
    'SVR Tuition study pack', `Saved ${day} (IST)`, `Upcoming work through ${end}`,
    '', 'HOMEWORK',
    ...(homework.data ?? []).map(row => `${row.due_date ?? 'Undated'} | ${row.title}\n${(row.description ?? '').slice(0, 2000)}`),
    '', 'EXAMS', ...(exams.data ?? []).map(row => `${row.exam_date} ${row.start_time ?? ''} | ${row.name} (${row.category ?? 'exam'})`),
    '', 'PUBLISHED TUITION TIMINGS', ...(timings.data ?? []).map(row => {
      if (row.is_holiday) return `${row.date} | Holiday`
      const sessions = [
        row.morning_active && row.morning_start_time,
        row.evening_active && row.evening_start_time,
      ].filter(Boolean).join(', ')
      return `${row.date} | ${sessions || 'No published session'}`
    }),
    '', 'RECENT MATERIALS INDEX', ...(materials.data ?? []).map(row => row.title),
    '', 'Keep this file private. Open the app online for updates and material attachments.',
  ]
  return new Response(lines.join('\n'), {
    headers: {
      ...noStore,
      'Content-Type': 'text/plain; charset=utf-8',
      'Content-Disposition': `attachment; filename="svr-study-pack-${day}.txt"`,
    },
  })
}
