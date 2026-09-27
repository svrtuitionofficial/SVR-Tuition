import React, { useEffect, useMemo, useState } from 'react'
import { FlatList, Pressable, StyleSheet, View } from 'react-native'
import { listPerf } from '../../lib/device-tier'
import { Image } from 'expo-image'
import { Banknote, Camera, CheckCircle2, IndianRupee, MessageCircle, Pencil, Search, Smartphone, Trash2, Users, X } from 'lucide-react-native'
import { Avatar, Badge, Button, Card, CardHeader, DateField, EmptyState, ErrorState, IconButton, Input, ListRow, Screen, Segmented, Sheet, SkeletonList, Text, useToast } from '../../components/ui'
import { StudentQuickSheet } from '../../components/students/StudentQuickSheet'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { api, ApiError } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { formatRupees, getISTDateParts, getTodayIST, MONTH_NAMES } from '../../lib/date-utils'
import { haptics } from '../../lib/haptics'
import { isPaidLikePaymentStatus } from '../../lib/payment-status'
import { supabase } from '../../lib/supabase'
import { pickImage, uploadFile, UploadCancelledError } from '../../lib/upload'
import { openWhatsApp, toWhatsAppNumber } from '../../lib/whatsapp'
import type { PickedFile } from '../../lib/file-validation'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Payment } from '../../types/database'

type StudentLite = { id: string; full_name: string | null; email: string; phone: string | null; father_phone: string | null; mother_phone: string | null }
type Method = 'cash' | 'gpay'
type Data = { students: StudentLite[]; payments: Payment[] }
type Form = { amount: string; method: Method; date: string; transactionId: string; proof: PickedFile | null; note: string }

const EDIT_WINDOW_MS = 24 * 60 * 60 * 1000
const emptyForm = (): Form => ({ amount: '', method: 'cash', date: getTodayIST(), transactionId: '', proof: null, note: '' })
const contactPhone = (s: StudentLite) => s.phone || s.father_phone || s.mother_phone

export default function FeesScreen({ navigation, route }: TutorScreenProps<'TutorFees'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const [search, setSearch] = useState('')
  const [student, setStudent] = useState<StudentLite | null>(null)
  const [editing, setEditing] = useState<Payment | null>(null)
  const [quick, setQuick] = useState<StudentLite | null>(null)
  const [form, setForm] = useState<Form>(emptyForm)
  const [saving, setSaving] = useState(false)

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const { data: links, error: lErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    if (lErr) throw lErr
    if (!links?.length) return { students: [], payments: [] }
    const { data: enrollments, error: eErr } = await supabase.from('enrollments').select('student_id').in('batch_id', links.map((l) => l.batch_id)).eq('is_active', true)
    if (eErr) throw eErr
    const ids = [...new Set((enrollments || []).map((e) => e.student_id))]
    if (!ids.length) return { students: [], payments: [] }
    const { year } = getISTDateParts(new Date())
    const [{ data: profiles, error: pErr }, { data: payments, error: payErr }] = await Promise.all([
      supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone').in('id', ids).eq('is_active', true).order('full_name'),
      supabase.from('payments').select('*').in('student_id', ids).gte('year', year - 1).order('created_at', { ascending: false }).limit(300),
    ])
    if (pErr) throw pErr
    // ponytail: payments SELECT needs the tutor RLS policy; until applied, list still works without status badges.
    if (payErr) console.warn('[TutorFees] payments query failed:', payErr.message)
    return { students: (profiles || []) as StudentLite[], payments: (payments || []) as Payment[] }
  }, { cacheKey: `tutor-fees:${uid}`, deps: [uid] })
  const pull = usePullRefresh(refresh, refreshing)

  const { month: curMonth, year: curYear } = getISTDateParts(new Date())
  const paidThisMonth = useMemo(() => new Set((data?.payments || []).filter((p) => isPaidLikePaymentStatus(p.status) && p.month === curMonth && p.year === curYear).map((p) => p.student_id)), [data, curMonth, curYear])
  const studentMap = useMemo(() => new Map((data?.students || []).map((s) => [s.id, s])), [data])
  const myRecent = useMemo(() => (data?.payments || []).filter((p) => p.paid_by === uid).slice(0, 10), [data, uid])
  const canEdit = (p: Payment) => p.paid_by === uid && !p.verified_by && Date.now() - new Date(p.created_at).getTime() < EDIT_WINDOW_MS

  const filtered = useMemo(() => {
    const q = search.toLowerCase().trim()
    const list = data?.students || []
    return q ? list.filter((s) => s.full_name?.toLowerCase().includes(q) || s.email.toLowerCase().includes(q)) : list
  }, [data, search])

  // Deep link from chat/other screens: open the sheet for a given student once loaded.
  useEffect(() => {
    const target = route.params?.studentId && studentMap.get(route.params.studentId)
    if (target && !student) openFor(target)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [route.params?.studentId, studentMap])

  const openFor = (s: StudentLite) => { haptics.lightClick(); setEditing(null); setForm(emptyForm()); setStudent(s) }
  const openEdit = (p: Payment) => {
    const s = studentMap.get(p.student_id)
    if (!s) return
    haptics.lightClick()
    setEditing(p)
    setForm({ amount: String(Math.round(p.amount / 100)), method: p.payment_method === 'gpay' ? 'gpay' : 'cash', date: (p.paid_at || p.created_at).slice(0, 10), transactionId: p.transaction_id || '', proof: null, note: p.description || '' })
    setStudent(s)
  }
  const close = () => { if (!saving) { setStudent(null); setEditing(null) } }
  const set = <K extends keyof Form>(k: K) => (v: Form[K]) => setForm((f) => ({ ...f, [k]: v }))

  const attachProof = async (source: 'camera' | 'library') => {
    try {
      const file = await pickImage(source)
      if (file) set('proof')(file)
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'Could not pick image')
    }
  }

  const submit = async () => {
    if (!student) return
    const rupees = Number(form.amount)
    if (!Number.isInteger(rupees) || rupees <= 0) { toast.error('Enter a valid amount in rupees'); return }
    if (form.method === 'gpay' && !form.transactionId.trim() && !form.proof && !editing?.proof_url) { toast.error('For GPay, enter the transaction ID or attach the screenshot'); return }
    const [y, m] = form.date.split('-').map(Number)
    setSaving(true)
    try {
      let proofUrl: string | null = editing?.proof_url ?? null
      if (form.method === 'gpay' && form.proof) proofUrl = (await uploadFile(form.proof, 'payment_proof', student.id)).url
      if (form.method === 'cash') proofUrl = null
      const body = {
        paymentId: editing?.id, studentId: student.id, amount: rupees * 100, month: m, year: y, status: 'paid', paymentMethod: form.method, paidAt: form.date, proofUrl,
        transactionId: form.method === 'gpay' ? form.transactionId.trim().toUpperCase() || null : null,
        description: form.note.trim() || `Fee collected (${form.method === 'gpay' ? 'GPay' : 'Cash'}) for ${MONTH_NAMES[m - 1]} ${y}`,
      }
      await api('/api/payments/record', { method: editing ? 'PATCH' : 'POST', body })
      haptics.successPattern()
      toast.success(`${formatRupees(rupees * 100)} ${editing ? 'updated' : 'recorded'} for ${student.full_name || student.email}`)
      setStudent(null); setEditing(null)
      await refetch()
    } catch (err) {
      if (err instanceof UploadCancelledError) return
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to save payment. Check connection and try again.')
    } finally { setSaving(false) }
  }

  const undo = async (p: Payment) => {
    const who = studentMap.get(p.student_id)?.full_name || 'this student'
    if (!(await confirm(`Remove the ${formatRupees(p.amount)} entry for ${who}? This cannot be undone.`, { destructive: true, confirmLabel: 'Remove' }))) return
    try {
      await api(`/api/payments/record?paymentId=${encodeURIComponent(p.id)}`, { method: 'DELETE' })
      toast.success('Entry removed')
      await refetch()
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Could not remove entry')
    }
  }

  const remind = async (s: StudentLite) => {
    const ok = await openWhatsApp(contactPhone(s), `Hi ${s.full_name || ''}, gentle reminder from SVR Tuition: the fee for ${MONTH_NAMES[curMonth - 1]} ${curYear} is pending. Please pay by cash or GPay at the next class. Thank you!`)
    if (!ok) toast.error('No phone number on this profile')
  }

  const green = isDark ? palette.green[400] : palette.green[600]

  return (
    <Screen scroll={false} padded={false}>
      <FlatList
        data={filtered}
        keyExtractor={(s) => s.id}
        contentContainerStyle={{ padding: spacing.lg, gap: spacing.sm }}
        {...listPerf}
        refreshing={pull.refreshing}
        onRefresh={pull.onRefresh}
        keyboardShouldPersistTaps="handled"
        ListHeaderComponent={
          <View style={{ gap: spacing.md, marginBottom: spacing.sm }}>
            <View style={styles.row}>
              <View style={[styles.iconBox, { backgroundColor: isDark ? 'rgba(34,197,94,0.2)' : 'rgba(22,163,74,0.1)' }]}><IndianRupee size={18} color={green} /></View>
              <View style={{ flex: 1 }}>
                <Text variant="title">Fee Collection</Text>
                <Text variant="caption" tone="muted">Tap a student to record fees. Tap the avatar for a quick overview.</Text>
              </View>
            </View>
            <View style={styles.rowBetween}>
              <View style={styles.row}><Users size={16} color={green} /><Text variant="label">Students</Text></View>
              <Badge label={`${paidThisMonth.size}/${data?.students.length ?? 0} paid ${MONTH_NAMES[curMonth - 1].slice(0, 3)}`} tone={paidThisMonth.size === (data?.students.length ?? 0) && paidThisMonth.size > 0 ? 'success' : 'neutral'} />
            </View>
            <Input placeholder="Search by name or email..." value={search} onChangeText={setSearch} autoCapitalize="none" left={<Search size={18} color={colors.mutedForeground} />} right={search ? <IconButton label="Clear search" onPress={() => setSearch('')} size={32}><X size={16} color={colors.mutedForeground} /></IconButton> : undefined} />
          </View>
        }
        ListEmptyComponent={loading && !data ? <SkeletonList count={6} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
          <EmptyState title="No students found" description={search ? 'Try a different search keyword' : 'No active students in your assigned batches.'} icon={<Users size={26} color={colors.mutedForeground} />} />
        )}
        renderItem={({ item }) => {
          const paid = paidThisMonth.has(item.id)
          return (
            <ListRow
              title={item.full_name || 'Student'}
              subtitle={item.email}
              left={<Pressable onPress={() => setQuick(item)} accessibilityLabel={`Overview of ${item.full_name || 'student'}`} hitSlop={6}><Avatar name={item.full_name || 'Student'} email={item.email} size={40} /></Pressable>}
              badge={paid ? <Badge label="Paid" tone="success" icon={<CheckCircle2 size={12} color={green} />} /> : <Badge label="Due" tone="warning" />}
              right={!paid && toWhatsAppNumber(contactPhone(item)) ? <IconButton label="Send WhatsApp reminder" onPress={() => remind(item)} size={40}><MessageCircle size={18} color={green} /></IconButton> : undefined}
              chevron={false}
              onPress={() => openFor(item)}
            />
          )
        }}
        ListFooterComponent={myRecent.length ? (
          <Card style={{ marginTop: spacing.md }}>
            <CardHeader title="Recently recorded by you" subtitle="Edit or undo within 24 hours, until admin verifies" />
            {myRecent.map((p, i) => (
              <View key={p.id} style={[styles.recent, i < myRecent.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                <View style={{ flex: 1 }}>
                  <Text variant="label" numberOfLines={1}>{studentMap.get(p.student_id)?.full_name || 'Student'}</Text>
                  <Text variant="small" tone="muted">{p.month ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : p.year} · {p.payment_method === 'gpay' ? 'GPay' : 'Cash'}{p.transaction_id ? ` · ${p.transaction_id}` : ''}{p.verified_by ? ' · Verified' : ''}</Text>
                </View>
                <Text variant="subheading" style={{ color: green }}>{formatRupees(p.amount)}</Text>
                {canEdit(p) ? (
                  <>
                    <IconButton label="Edit entry" onPress={() => openEdit(p)} size={36}><Pencil size={15} color={colors.foreground} /></IconButton>
                    <IconButton label="Undo entry" onPress={() => undo(p)} size={36}><Trash2 size={15} color={colors.destructive} /></IconButton>
                  </>
                ) : null}
              </View>
            ))}
          </Card>
        ) : null}
      />

      <Sheet visible={!!student} onClose={close} title={editing ? 'Edit Fee Entry' : 'Record Fee'} subtitle={student ? `${student.full_name || 'Student'} · ${student.email}` : undefined}
        footer={<><Button title="Cancel" variant="outline" onPress={close} style={{ flex: 1 }} disabled={saving} /><Button title={saving ? 'Saving...' : editing ? 'Update' : 'Save Payment'} onPress={submit} loading={saving} style={{ flex: 1 }} /></>}>
        <Input label="Amount (₹)" required keyboardType="number-pad" value={form.amount} onChangeText={set('amount')} placeholder="e.g. 1500" autoFocus={!editing} left={<IndianRupee size={18} color={colors.mutedForeground} />} />
        <View style={{ gap: 6 }}>
          <Text variant="label">Payment Method</Text>
          <Segmented<Method> value={form.method} onChange={set('method')} options={[{ value: 'cash', label: 'Cash' }, { value: 'gpay', label: 'GPay' }]} />
        </View>
        <DateField label="Date Received" required value={form.date} onChange={set('date')} maximumDate={new Date()} />
        {form.method === 'gpay' ? (
          <>
            <Input label="GPay Transaction ID" value={form.transactionId} onChangeText={set('transactionId')} autoCapitalize="characters" placeholder="UPI ref / UTR" hint="Optional if screenshot attached" left={<Smartphone size={18} color={colors.mutedForeground} />} />
            <View style={{ gap: 6 }}>
              <Text variant="label">Screenshot (optional)</Text>
              {form.proof ? (
                <View style={[styles.proof, { borderColor: colors.inputBorder }]}>
                  <Image source={{ uri: form.proof.uri }} style={styles.proofImg} contentFit="cover" />
                  <View style={{ flex: 1 }}><Text variant="small" numberOfLines={2}>{form.proof.name}</Text></View>
                  <IconButton label="Remove screenshot" onPress={() => set('proof')(null)} size={36}><X size={16} color={colors.foreground} /></IconButton>
                </View>
              ) : (
                <View style={{ gap: 6 }}>
                  {editing?.proof_url ? <Text variant="small" tone="muted">Existing screenshot kept unless you attach a new one.</Text> : null}
                  <View style={{ flexDirection: 'row', gap: spacing.sm }}>
                    <Button title="Take Photo" size="sm" variant="outline" onPress={() => attachProof('camera')} icon={<Camera size={16} color={colors.foreground} />} style={{ flex: 1 }} />
                    <Button title="Choose Image" size="sm" variant="outline" onPress={() => attachProof('library')} style={{ flex: 1 }} />
                  </View>
                </View>
              )}
            </View>
          </>
        ) : (
          <View style={[styles.hint, { backgroundColor: colors.surface }]}><Banknote size={16} color={colors.mutedForeground} /><Text variant="small" tone="muted" style={{ flex: 1 }}>Cash received in hand. Admin can verify later from Payments.</Text></View>
        )}
        <Input label="Note" value={form.note} onChangeText={set('note')} placeholder="Optional (e.g. partial fee, late fee)" multiline />
      </Sheet>

      <StudentQuickSheet student={quick} onClose={() => setQuick(null)} onRecordFee={(s) => { const full = studentMap.get(s.id); if (full) openFor(full) }} onChat={(s) => navigation.navigate('TutorChat', { studentId: s.id, studentName: s.full_name, studentEmail: s.email })} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, flexShrink: 1 },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  iconBox: { width: 36, height: 36, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  recent: { flexDirection: 'row', alignItems: 'center', gap: spacing.xs, paddingVertical: spacing.sm },
  proof: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderWidth: 1, borderRadius: radius.md },
  proofImg: { width: 56, height: 56, borderRadius: radius.sm },
  hint: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md },
})
