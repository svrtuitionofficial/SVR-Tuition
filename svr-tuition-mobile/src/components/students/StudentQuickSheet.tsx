import React from 'react'
import { StyleSheet, View } from 'react-native'
import { Award, BookOpen, ClipboardCheck, IndianRupee, MessageSquare, Phone } from 'lucide-react-native'
import { Avatar, Badge, Button, LoadingState, Sheet, Text } from '../ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, getDaysAgoIST, getISTDateParts, MONTH_NAMES } from '../../lib/date-utils'
import { isPaidLikePaymentStatus } from '../../lib/payment-status'
import { openWhatsApp } from '../../lib/whatsapp'
import { palette, radius, spacing, useTheme } from '../../theme'

export type QuickStudent = { id: string; full_name: string | null; email: string }
type Props = { student: QuickStudent | null; onClose: () => void; onChat?: (s: QuickStudent) => void; onRecordFee?: (s: QuickStudent) => void }
type MarkRow = { score: number; created_at: string; exam: { name: string; total_marks: number | null } | { name: string; total_marks: number | null }[] | null }
type Summary = { present: number; total: number; marks: { name: string; score: number; total: number }[]; lastPaid: string | null; paidThisMonth: boolean; ungraded: number; phone: string | null }

/** One-tap student overview for tutors: attendance %, last marks, fee status, contact. */
export function StudentQuickSheet({ student, onClose, onChat, onRecordFee }: Props) {
  const { colors, isDark } = useTheme()
  const id = student?.id ?? null
  const { data, loading, error } = useAsyncData<Summary>(async () => {
    const { month, year } = getISTDateParts(new Date())
    const [att, marks, pays, hw, prof] = await Promise.all([
      supabase.from('attendance').select('status').eq('student_id', id!).gte('date', getDaysAgoIST(60)),
      supabase.from('marks').select('score, created_at, exam:exam_id(name, total_marks)').eq('student_id', id!).order('created_at', { ascending: false }).limit(3),
      supabase.from('payments').select('month, year, status').eq('student_id', id!).order('created_at', { ascending: false }).limit(12),
      supabase.from('homework_submissions').select('id', { count: 'exact', head: true }).eq('student_id', id!).is('grade', null),
      supabase.from('profiles').select('phone, father_phone, mother_phone').eq('id', id!).maybeSingle(),
    ])
    const rows = att.data || []
    const paid = (pays.data || []).filter((p) => isPaidLikePaymentStatus(p.status) && p.month && p.year)
    const last = paid.sort((a, b) => (b.year! - a.year!) || (b.month! - a.month!))[0]
    return {
      present: rows.filter((r) => r.status === 'present' || r.status === 'late').length,
      total: rows.length,
      marks: ((marks.data || []) as unknown as MarkRow[]).map((m) => { const e = Array.isArray(m.exam) ? m.exam[0] : m.exam; return { name: e?.name || 'Exam', score: m.score, total: e?.total_marks || 100 } }),
      lastPaid: last ? `${MONTH_NAMES[last.month! - 1]} ${last.year}` : null,
      paidThisMonth: paid.some((p) => p.month === month && p.year === year),
      ungraded: hw.count || 0,
      phone: prof.data?.phone || prof.data?.father_phone || prof.data?.mother_phone || null,
    }
  }, { enabled: !!id, deps: [id], refetchOnFocus: false, cacheKey: id ? `student-quick:${id}` : undefined })

  const pct = data && data.total > 0 ? Math.round((data.present / data.total) * 100) : null
  const pctColor = pct === null ? colors.mutedForeground : pct >= 75 ? palette.green[600] : pct >= 50 ? palette.amber[600] : palette.red[600]
  const name = student?.full_name || 'Student'

  return (
    <Sheet visible={!!student} onClose={onClose} headerComponent={student ? (
      <View style={styles.head}>
        <Avatar name={name} email={student.email} size={48} />
        <View style={{ flex: 1 }}>
          <Text variant="heading" numberOfLines={1}>{name}</Text>
          <Text variant="small" tone="muted" numberOfLines={1}>{student.email}</Text>
        </View>
      </View>
    ) : undefined}>
      {loading && !data ? <LoadingState label="Loading student summary..." /> : error && !data ? <Text variant="caption" tone="destructive">Could not load summary.</Text> : data ? (
        <>
          <View style={styles.tiles}>
            <View style={[styles.tile, { backgroundColor: colors.surface }]}>
              <ClipboardCheck size={16} color={pctColor} />
              <Text variant="heading" style={{ color: pctColor }}>{pct === null ? '—' : `${pct}%`}</Text>
              <Text variant="small" tone="muted">Attendance · 60d</Text>
            </View>
            <View style={[styles.tile, { backgroundColor: colors.surface }]}>
              <IndianRupee size={16} color={data.paidThisMonth ? palette.green[600] : palette.amber[600]} />
              <Text variant="heading" style={{ color: data.paidThisMonth ? palette.green[600] : palette.amber[600] }}>{data.paidThisMonth ? 'Paid' : 'Due'}</Text>
              <Text variant="small" tone="muted" numberOfLines={1}>{data.lastPaid ? `Last: ${data.lastPaid}` : 'No fee record'}</Text>
            </View>
            <View style={[styles.tile, { backgroundColor: colors.surface }]}>
              <BookOpen size={16} color={data.ungraded > 0 ? palette.rose[600] : colors.mutedForeground} />
              <Text variant="heading" style={{ color: data.ungraded > 0 ? palette.rose[600] : colors.foreground }}>{data.ungraded}</Text>
              <Text variant="small" tone="muted">Ungraded HW</Text>
            </View>
          </View>

          <View style={{ gap: 6 }}>
            <View style={styles.row}><Award size={16} color={colors.mutedForeground} /><Text variant="label">Recent marks</Text></View>
            {data.marks.length === 0 ? <Text variant="small" tone="muted">No marks entered yet.</Text> : data.marks.map((m, i) => {
              const p = Math.round((m.score / (m.total || 100)) * 100)
              return (
                <View key={`${m.name}-${i}`} style={styles.rowBetween}>
                  <Text variant="small" numberOfLines={1} style={{ flex: 1 }}>{m.name}</Text>
                  <Badge label={`${m.score}/${m.total} · ${p}%`} tone={p >= 40 ? 'success' : 'destructive'} />
                </View>
              )
            })}
          </View>

          <View style={[styles.row, { marginTop: spacing.sm, gap: spacing.sm }]}>
            {onChat ? <Button title="Chat" size="sm" onPress={() => { onClose(); onChat(student!) }} icon={<MessageSquare size={16} color={palette.white} />} style={{ flex: 1 }} /> : null}
            {onRecordFee ? <Button title="Record Fee" size="sm" variant="outline" onPress={() => { onClose(); onRecordFee(student!) }} icon={<IndianRupee size={16} color={colors.foreground} />} style={{ flex: 1 }} /> : null}
            {data.phone ? <Button title="WhatsApp" size="sm" variant="outline" onPress={() => openWhatsApp(data.phone, `Hi, this is ${name}'s tutor from SVR Tuition.`)} icon={<Phone size={16} color={isDark ? palette.green[400] : palette.green[600]} />} style={{ flex: 1 }} /> : null}
          </View>
        </>
      ) : null}
    </Sheet>
  )
}

const styles = StyleSheet.create({
  head: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, flex: 1 },
  tiles: { flexDirection: 'row', gap: spacing.sm },
  tile: { flex: 1, padding: spacing.sm, borderRadius: radius.md, gap: 2, alignItems: 'flex-start' },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.xs },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
})
