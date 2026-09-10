import React, { useEffect, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertTriangle, CheckCircle2, Clock, RefreshCw, Trash2 } from 'lucide-react-native'
import { describeQueueEntry, flushOfflineQueue, onQueueChange, removeQueueEntry, type QueueEntry } from '../../lib/offline-queue'
import { useOnline } from '../../hooks/useOnline'
import { confirm } from '../../lib/confirm'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Badge, Button, IconButton, Sheet, Text, useToast } from '../ui'

const KIND_LABEL: Record<string, string> = {
  'attendance-save': 'Attendance',
  'marks-save': 'Marks',
  'chat-message': 'Message',
  'homework-submit': 'Homework',
}

function timeLabel(ts: number): string {
  const d = new Date(ts)
  const sameDay = d.toDateString() === new Date().toDateString()
  const time = d.toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit', hour12: true })
  return sameDay ? time : `${d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })} ${time}`
}

/** Lists queued offline writes with per-item status, Retry now and Discard. Opened from the OfflineBanner. */
export function OfflineQueueSheet({ visible, onClose }: { visible: boolean; onClose: () => void }) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const online = useOnline()
  const [entries, setEntries] = useState<QueueEntry[]>([])
  const [flushing, setFlushing] = useState(false)

  useEffect(() => onQueueChange(setEntries), [])

  const retryAll = async () => {
    if (!online) { toast.info('Still offline', 'Changes will sync automatically when you reconnect.'); return }
    setFlushing(true)
    try {
      const r = await flushOfflineQueue()
      if (r.sent > 0) toast.success(`Synced ${r.sent} change${r.sent === 1 ? '' : 's'}`)
      if (r.failed > 0) toast.error(`${r.failed} change${r.failed === 1 ? '' : 's'} could not be saved`)
      if (r.sent === 0 && r.failed === 0 && r.remaining > 0) toast.info('Server not reachable yet. Will keep retrying.')
    } finally {
      setFlushing(false)
    }
  }

  const discard = async (e: QueueEntry) => {
    const ok = await confirm(`Discard "${describeQueueEntry(e)}"? This change will not be saved.`, { title: 'Discard queued change', confirmLabel: 'Discard', destructive: true })
    if (!ok) return
    await removeQueueEntry(e.id)
    toast.info('Queued change discarded')
  }

  return (
    <Sheet visible={visible} onClose={onClose} title="Pending sync" subtitle={entries.length ? `${entries.length} change${entries.length === 1 ? '' : 's'} waiting to reach the server` : 'Everything is saved'} footer={entries.length ? (
      <Button title={flushing ? 'Syncing…' : 'Retry now'} loading={flushing} onPress={retryAll} fullWidth style={{ flex: 1 }} icon={<RefreshCw size={16} color="#fff" />} />
    ) : undefined}>
      {entries.length === 0 ? (
        <View style={styles.empty}>
          <CheckCircle2 size={28} color={palette.emerald[500]} />
          <Text variant="subheading" style={{ marginTop: spacing.sm }}>All changes synced</Text>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Nothing is waiting. Work done while offline will appear here until it reaches the server.</Text>
        </View>
      ) : (
        <View style={{ gap: spacing.sm }}>
          <View style={[styles.note, { backgroundColor: online ? (isDark ? 'rgba(16,185,129,0.12)' : palette.emerald[50]) : (isDark ? 'rgba(245,158,11,0.15)' : palette.amber[50]) }]}>
            <Text variant="small" style={{ color: online ? palette.emerald[isDark ? 400 : 700] : palette.amber[isDark ? 400 : 800] }}>
              {online ? 'You are online. These will be sent automatically; tap Retry now to push immediately.' : 'You are offline. These are saved on this device and will sync as soon as you reconnect.'}
            </Text>
          </View>
          {entries.map((e) => {
            const failing = e.retryCount > 0
            return (
              <View key={e.id} style={[styles.row, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <View style={[styles.chip, { backgroundColor: failing ? (isDark ? 'rgba(244,63,94,0.2)' : palette.rose[50]) : colors.muted }]}>
                  {failing ? <AlertTriangle size={18} color={palette.rose[isDark ? 400 : 600]} /> : <Clock size={18} color={colors.mutedForeground} />}
                </View>
                <View style={{ flex: 1, gap: 2 }}>
                  <Text variant="label" numberOfLines={2}>{describeQueueEntry(e)}</Text>
                  <Text variant="small" tone="muted">Queued at {timeLabel(e.createdAt)}</Text>
                  <View style={{ flexDirection: 'row', gap: 6, flexWrap: 'wrap', marginTop: 2 }}>
                    <Badge label={KIND_LABEL[e.meta.kind] ?? e.meta.kind} tone="neutral" />
                    <Badge label={failing ? `Retrying (${e.retryCount})` : 'Pending'} tone={failing ? 'warning' : 'info'} />
                  </View>
                  {failing && e.lastError ? <Text variant="small" tone="destructive" numberOfLines={2}>{e.lastError}</Text> : null}
                </View>
                <IconButton label="Discard queued change" size={40} onPress={() => discard(e)}><Trash2 size={18} color={colors.mutedForeground} /></IconButton>
              </View>
            )
          })}
        </View>
      )}
    </Sheet>
  )
}

const styles = StyleSheet.create({
  empty: { alignItems: 'center', padding: spacing.xxl, gap: 4 },
  note: { padding: spacing.md, borderRadius: radius.md },
  row: { flexDirection: 'row', alignItems: 'flex-start', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  chip: { width: 36, height: 36, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
})
