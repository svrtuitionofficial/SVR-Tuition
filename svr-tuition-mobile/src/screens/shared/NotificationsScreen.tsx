import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { FlatList, Pressable, StyleSheet, View } from 'react-native'
import { listPerf } from '../../lib/device-tier'
import { useNavigation } from '@react-navigation/native'
import { Award, Bell, BellRing, CheckCheck, ChevronRight, Clock, FileText, MessageSquare, Search, Sparkles, X } from 'lucide-react-native'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { getTodayIST, getTomorrowIST, formatRelativeTime, formatDateTime } from '../../lib/date-utils'
import { haptics } from '../../lib/haptics'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Badge, Button, IconButton, Input, LoadingState, Screen, Segmented, Sheet, Text, useToast, ErrorState } from '../../components/ui'
import { roleTarget } from '../../navigation/roleNav'
import type { UserRole } from '../../types/database'

type Kind = 'message' | 'homework-due' | 'test-due' | 'result' | 'announcement' | 'general'
export type NotificationItem = { id: string; title: string; message: string; created_at: string; link?: string | null; kind: Kind; is_read: boolean; sender_name?: string | null }
type Tab = 'all' | 'unread' | 'messages' | 'academic' | 'announcements'

/** Ported from NotificationPageClient (all roles). */
export async function fetchNotificationFeed(uid: string, role: UserRole): Promise<NotificationItem[]> {
  const items: NotificationItem[] = []
  const chatPath = `/${role}/chat`
  const { data: messages } = await supabase.from('messages').select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at').eq('receiver_id', uid).order('created_at', { ascending: false }).limit(20)
  const senderIds = Array.from(new Set((messages ?? []).map((m: any) => m.sender_id).filter(Boolean)))
  let senders: Record<string, string> = {}
  if (senderIds.length) {
    const { data: profiles } = await supabase.from('profiles').select('id, full_name').in('id', senderIds)
    senders = Object.fromEntries((profiles ?? []).map((p: any) => [p.id, p.full_name]))
  }
  const fallbackSender = role === 'tutor' || role === 'admin' ? 'Student' : 'Tutor'
  for (const m of (messages ?? []) as any[]) {
    const senderName = senders[m.sender_id] || fallbackSender
    items.push({ id: `msg-${m.id}`, title: `Message from ${senderName}`, message: m.text || (m.attachment_name ? `Attached file: ${m.attachment_name}` : 'New message received'), created_at: m.created_at, link: chatPath, kind: 'message', is_read: Boolean(m.is_read), sender_name: senderName })
  }
  const { data: notifs } = await supabase.from('notifications').select('id, title, message, link, read, created_at, sender_name' as any).eq('user_id', uid).order('created_at', { ascending: false }).limit(30)
  for (const n of (notifs ?? []) as any[]) {
    items.push({ id: `notif-${n.id}`, title: n.title || 'Tuition Update', message: n.message || 'You have an update.', created_at: n.created_at, link: n.link, kind: 'announcement', is_read: Boolean(n.read), sender_name: n.sender_name ?? null })
  }
  if (role === 'student') {
    const { data: enr } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
    const batchIds = (enr ?? []).map((e: any) => e.batch_id)
    if (batchIds.length) {
      const today = getTodayIST()
      const tomorrow = getTomorrowIST()
      const [{ data: hw }, { data: tests }] = await Promise.all([
        supabase.from('homework').select('id, title, due_date').in('batch_id', batchIds).gte('due_date', today).lte('due_date', tomorrow).limit(5),
        supabase.from('test_papers').select('id, title, test_date').in('batch_id', batchIds).gte('test_date', today).order('test_date', { ascending: true }).limit(3),
      ])
      const now = new Date().toISOString()
      for (const h of (hw ?? []) as any[]) {
        const dueToday = String(h.due_date).slice(0, 10) === today
        items.push({ id: `hw-${h.id}`, title: dueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow', message: `"${h.title}" is due ${dueToday ? 'today' : 'tomorrow'}. Click to upload submission.`, created_at: now, link: '/student/homework', kind: 'homework-due', is_read: false })
      }
      for (const t of (tests ?? []) as any[]) {
        items.push({ id: `test-${t.id}`, title: '📝 Upcoming Test Paper', message: `"${t.title}" is scheduled on ${t.test_date}. Prepare well!`, created_at: now, link: '/student/test-papers', kind: 'test-due', is_read: false })
      }
    }
  }
  return items.sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
}

export default function NotificationsScreen() {
  const navigation = useNavigation<any>()
  const { profile, role } = useAuth()
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const uid = profile?.id
  const [items, setItems] = useState<NotificationItem[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<unknown>(null)
  const [tab, setTab] = useState<Tab>('all')
  const [search, setSearch] = useState('')
  const [detail, setDetail] = useState<NotificationItem | null>(null)

  const load = useCallback(async () => {
    if (!uid || !role) return
    try {
      setItems(await fetchNotificationFeed(uid, role))
      setError(null)
    } catch (e) {
      setError(e)
    } finally {
      setLoading(false)
    }
  }, [uid, role])

  useEffect(() => {
    load()
    if (!uid) return
    const channel = supabase
      .channel(`notification-page-realtime-${uid}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'messages', filter: `receiver_id=eq.${uid}` }, load)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'notifications', filter: `user_id=eq.${uid}` }, load)
      .subscribe()
    return () => { supabase.removeChannel(channel) }
  }, [uid, load])

  const unread = items.filter((i) => !i.is_read).length
  const counts = useMemo(() => ({
    messages: items.filter((i) => i.kind === 'message').length,
    academic: items.filter((i) => ['homework-due', 'test-due', 'result'].includes(i.kind)).length,
    announcements: items.filter((i) => ['announcement', 'general'].includes(i.kind)).length,
  }), [items])

  const filtered = useMemo(() => {
    let list = items
    if (tab === 'unread') list = list.filter((i) => !i.is_read)
    else if (tab === 'messages') list = list.filter((i) => i.kind === 'message')
    else if (tab === 'academic') list = list.filter((i) => ['homework-due', 'test-due', 'result'].includes(i.kind))
    else if (tab === 'announcements') list = list.filter((i) => ['announcement', 'general'].includes(i.kind))
    const q = search.trim().toLowerCase()
    if (q) list = list.filter((i) => i.title.toLowerCase().includes(q) || i.message.toLowerCase().includes(q))
    return list
  }, [items, tab, search])

  const markAllRead = async () => {
    if (!uid) return
    setItems((list) => list.map((i) => ({ ...i, is_read: true })))
    await Promise.all([
      (supabase as any).from('notifications').update({ read: true }).eq('user_id', uid).eq('read', false),
      (supabase as any).from('messages').update({ is_read: true }).eq('receiver_id', uid).eq('is_read', false),
    ])
    haptics.successPattern()
    toast.success('All notifications marked as read')
  }

  const onItem = (item: NotificationItem) => {
    haptics.lightClick()
    setItems((list) => list.map((i) => (i.id === item.id ? { ...i, is_read: true } : i)))
    const target = roleTarget(item.link, role)
    if (target) navigation.navigate(target.screen, target.params)
    else setDetail(item)
  }

  const kindVisual = (kind: Kind) => {
    switch (kind) {
      case 'message': return { bg: isDark ? 'rgba(244,63,94,0.2)' : palette.rose[100], fg: palette.rose[isDark ? 400 : 600], Icon: MessageSquare, cta: 'Reply' }
      case 'homework-due': return { bg: isDark ? 'rgba(245,158,11,0.2)' : palette.amber[100], fg: palette.amber[isDark ? 400 : 600], Icon: Clock, cta: 'Submit' }
      case 'test-due': return { bg: isDark ? 'rgba(59,130,246,0.2)' : palette.blue[100], fg: palette.blue[isDark ? 400 : 600], Icon: FileText, cta: 'View' }
      case 'result': return { bg: isDark ? 'rgba(16,185,129,0.2)' : palette.emerald[100], fg: palette.emerald[isDark ? 400 : 600], Icon: Award, cta: 'Results' }
      default: return { bg: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[100], fg: palette.indigo[isDark ? 400 : 600], Icon: Bell, cta: 'Open' }
    }
  }

  return (
    <Screen scroll={false} padded={false}>
      <View style={[styles.header, { borderBottomColor: colors.border }]}>
        <View style={styles.titleRow}>
          <View style={[styles.chip, { backgroundColor: palette.indigo[600] }]}><BellRing size={20} color="#fff" /></View>
          <View style={{ flex: 1 }}>
            <Text variant="heading">Notifications</Text>
            <Text variant="small" tone="muted">{unread > 0 ? `${unread} unread update${unread === 1 ? '' : 's'}` : 'All caught up'}</Text>
          </View>
          {unread > 0 ? <Button title="Mark all read" variant="ghost" size="sm" onPress={markAllRead} icon={<CheckCheck size={14} color={colors.primary} />} /> : null}
        </View>
        <Input placeholder="Search..." value={search} onChangeText={setSearch} left={<Search size={16} color={colors.mutedForeground} />} right={search ? <Pressable onPress={() => setSearch('')} hitSlop={8}><X size={16} color={colors.mutedForeground} /></Pressable> : undefined} />
        <Segmented scrollable value={tab} onChange={setTab} options={[
          { value: 'all', label: 'All', count: items.length },
          { value: 'unread', label: 'Unread', count: unread },
          { value: 'messages', label: 'Messages', count: counts.messages },
          { value: 'academic', label: 'Academic', count: counts.academic },
          { value: 'announcements', label: 'Announcements', count: counts.announcements },
        ]} />
      </View>
      {loading ? <LoadingState label="Loading..." /> : error && items.length === 0 ? <View style={{ padding: spacing.lg }}><ErrorState error={error} onRetry={load} /></View> : (
        <FlatList
          data={filtered}
          keyExtractor={(i) => i.id}
          contentContainerStyle={{ padding: spacing.lg, gap: spacing.sm, paddingBottom: 40 }}
          {...listPerf}
          ListEmptyComponent={
            <View style={[styles.empty, { borderColor: colors.border, backgroundColor: colors.card }]}>
              <View style={[styles.chip, { backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50], width: 56, height: 56, borderRadius: 20 }]}><Sparkles size={26} color={palette.indigo[500]} /></View>
              <Text variant="subheading" style={{ marginTop: spacing.md }}>All caught up</Text>
              <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>{search ? 'No notifications match your search.' : 'New messages and test alerts will appear here.'}</Text>
            </View>
          }
          renderItem={({ item }) => {
            const v = kindVisual(item.kind)
            return (
              <Pressable accessibilityRole="button" onPress={() => onItem(item)} style={({ pressed }) => [styles.row, { backgroundColor: item.is_read ? colors.card : (isDark ? 'rgba(99,102,241,0.12)' : palette.indigo[50]), borderColor: item.is_read ? colors.cardBorder : (isDark ? palette.indigo[800] : palette.indigo[200]), opacity: pressed ? 0.85 : 1 }]}>
                <View style={[styles.chip, { backgroundColor: v.bg }]}><v.Icon size={18} color={v.fg} /></View>
                <View style={{ flex: 1, gap: 2 }}>
                  <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                    <Text variant="label" numberOfLines={1} style={{ flexShrink: 1 }}>{item.title}</Text>
                    {!item.is_read ? <View style={styles.dot} /> : null}
                  </View>
                  <Text variant="caption" tone="muted" numberOfLines={1}>{item.message}</Text>
                  <Text variant="small" tone="muted">{formatRelativeTime(item.created_at)}</Text>
                </View>
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 2 }}>
                  <Badge label={v.cta} tone="primary" />
                  <ChevronRight size={16} color={colors.mutedForeground} />
                </View>
              </Pressable>
            )
          }}
        />
      )}
      <Sheet visible={!!detail} onClose={() => setDetail(null)} title={detail?.title}>
        <Text variant="body">{detail?.message}</Text>
        <View style={[styles.meta, { backgroundColor: colors.muted }]}>
          <Text variant="small" tone="muted">Time: {detail ? formatDateTime(detail.created_at) : ''}</Text>
          {detail?.sender_name ? <Text variant="small" tone="muted">From: {detail.sender_name}</Text> : null}
        </View>
        <Button title="Close" variant="outline" onPress={() => setDetail(null)} />
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  header: { padding: spacing.lg, gap: spacing.md, borderBottomWidth: StyleSheet.hairlineWidth },
  titleRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  chip: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  dot: { width: 8, height: 8, borderRadius: 4, backgroundColor: palette.indigo[600] },
  empty: { alignItems: 'center', padding: spacing.xxl, borderRadius: radius.xl, borderWidth: 1, borderStyle: 'dashed' },
  meta: { padding: spacing.md, borderRadius: radius.md, gap: 2 },
})
